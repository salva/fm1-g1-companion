import 'dart:convert';
import 'dart:io';

import 'session.dart';

enum CaptureStage {
  reserving('Reservando FM-1'),
  reading('Leyendo el FM-1'),
  cancelling('Cancelando · esperando liberación o caducidad'),
  publishing('Guardando ZIP · espera a que termine'),
  checking('Verificando ZIP'),
  converting('Creando proyecto'),
  savingProject('Guardando proyecto · espera a que termine'),
  checkingProject('Reabriendo proyecto');

  const CaptureStage(this.label);
  final String label;
}

final jobName = RegExp(r'^job-[a-zA-Z0-9]{24}$');

Future<Json> recoverCapture(
  String id, {
  Future<String> Function(List<String>) invoke = run,
}) async {
  if (!jobName.hasMatch(id)) throw const FormatException('ID incorrecto');
  final Json result = jsonDecode(await invoke(['info', '--recover', id]));
  if (result['v'] != 1 || result['job'] != id || result['stage'] is! String) {
    throw const FormatException('Respuesta de recuperación incompatible');
  }
  return result;
}

/// Evidence of progress is never evidence of publication. Always reconcile
/// under the native directory lock after draining both pipes and waiting.
class CaptureJob {
  CaptureJob(this.base, this.withProject);
  final String base;
  final bool withProject;
  String get zip => '$base.zip';
  String get json => '$base.json';
  bool verified = false, ready = false, omitProject = false;
  String? failure, id;
  Process? _child;
  final events = CaptureEvents();
  CaptureStage get stage => omitProject && events.stage == CaptureStage.reading
      ? CaptureStage.cancelling
      : events.stage;
  double? get progress =>
      stage == CaptureStage.reading ? events.bytes / 1048576 : null;
  bool get canOmit =>
      withProject &&
      !omitProject &&
      [
        CaptureStage.publishing,
        CaptureStage.checking,
        CaptureStage.converting,
      ].contains(stage);

  void cancel() {
    if (stage != CaptureStage.reading && !canOmit) return;
    if (_child?.kill(ProcessSignal.sigint) == true) omitProject = true;
  }

  Future<void> start(
    String port,
    Json info, {
    required void Function() refresh,
    Future<String> Function(List<String>) invoke = run,
    Future<Process> Function(List<String>)? spawn,
  }) async {
    final args = [
      withProject ? 'capture' : 'dump',
      zip,
      if (withProject) json,
      '--port=$port',
    ];
    try {
      final Json intent = jsonDecode(
        await invoke([...args, '--prepare', jsonEncode(info)]),
      );
      if (intent['v'] != 1 || !jobName.hasMatch(intent['job'])) {
        throw const FormatException('Intención incompatible');
      }
      id = intent['job'];
      final command = [...args, '--job', id!];
      final p = _child =
          await (spawn?.call(command) ?? Process.start(cli, command));
      final errors = <int>[];
      final stderr = p.stderr.forEach(
        (chunk) => errors.addAll(chunk.take(4096 - errors.length)),
      );
      final output = p.stdout.forEach((chunk) {
        if (events.feed(chunk, id!)) refresh();
      });
      await Future.wait([output, stderr, p.exitCode]);
      final code = await p.exitCode;
      if (!events.complete(code)) {
        failure = 'Respuesta incompleta o incompatible. Revisa los archivos recuperados.';
      } else if (code != 0) {
        failure =
            '${stage.label}: ${utf8.decode(errors, allowMalformed: true).trim()}\n${events.remedy ?? ''}';
      }
    } catch (e) {
      failure = '${stage.label}: $e';
    } finally {
      _child = null;
    }
    if (id == null) return;
    try {
      final report = await recoverCapture(id!, invoke: invoke);
      if (report['stage'] == 'running') {
        failure =
            'En curso en otra ventana. Consulta Recuperar capturas más tarde.';
        return;
      }
      bool confirmed(String key, String path) =>
          report[key]?['path'] == File(path).absolute.path &&
          report[key]?['status'] == 'verified';
      verified = confirmed('zip', zip);
      ready = withProject && confirmed('project', json);
      if (!verified || (withProject && !ready && !omitProject)) {
        failure ??= 'Resultado sin confirmar. Revisa Recuperar capturas.';
      }
    } catch (e) {
      failure = '${failure ?? ''}\nNo se pudo reconciliar: $e';
    }
  }
}

class CaptureEvents {
  CaptureStage stage = CaptureStage.reserving;
  int bytes = 0, _seq = 0;
  String? terminal, remedy;
  final _line = <int>[];
  bool _invalid = false;
  final _artifacts = <String>{};

  bool complete(int code) =>
      !_invalid &&
      _line.isEmpty &&
      terminal != null &&
      ((terminal == 'done') == (code == 0));

  bool feed(List<int> chunk, String id) {
    if (_invalid) return false;
    final before = _seq;
    try {
      for (final byte in chunk) {
        if (byte == 10) {
          _parse(jsonDecode(utf8.decode(_line)), id);
          _line.clear();
        } else if (_line.length < 4096) {
          _line.add(byte);
        } else {
          throw const FormatException();
        }
      }
    } catch (_) {
      _invalid = true;
    }
    return _seq != before;
  }

  void _parse(Json event, String id) {
    if (terminal != null ||
        event['v'] != 1 ||
        event['job'] != id ||
        event['seq'] != ++_seq) {
      throw const FormatException();
    }
    final Json data = event['data'];
    switch (event['kind']) {
      case 'stage':
        final next = CaptureStage.values.byName(data['name']);
        if (next == CaptureStage.cancelling || next.index < stage.index) {
          throw const FormatException();
        }
        stage = next;
      case 'progress':
        final int value = data['bytes'];
        if (stage != CaptureStage.reading || value < bytes || value > 1048576) {
          throw const FormatException();
        }
        bytes = value;
      case 'artifact':
        final String role = data['role'];
        if (!{'zip', 'project'}.contains(role) ||
            !_artifacts.add(role) ||
            !RegExp(r'^[a-f0-9]{64}$').hasMatch(data['sha256'])) {
          throw const FormatException();
        }
      case 'done':
        if (!_artifacts.contains('zip')) throw const FormatException();
        terminal = 'done';
      case 'error':
        if (data['code'] is! String) throw const FormatException();
        remedy = data['remedy'] as String;
        terminal = 'error';
      case 'cancelled':
        terminal = 'cancelled';
      default:
        throw const FormatException();
    }
  }
}
