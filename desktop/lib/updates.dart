import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import 'session.dart';

class FirmwareUpdate {
  FirmwareUpdate(this.job, {this.firmware});

  final String job;
  final String? firmware;
  String status = 'Preparando actualización…';
  String? logPath;
  bool verified = false;
  bool logError = false;
  final _recent = <String>[];

  String get details => [
    'Carpeta de recuperación: $job',
    if (logPath != null) 'Registro local: $logPath',
    if (logError) 'No se pudo guardar todo el registro local.',
    ..._recent,
  ].join('\n');

  static Future<FirmwareUpdate?> choose({required bool resume}) async {
    if (resume) {
      final path = await getDirectoryPath(
        confirmButtonText: 'Usar carpeta de recuperación',
      );
      return path == null ? null : FirmwareUpdate(path);
    }
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(label: 'Firmware G1', extensions: ['g1update']),
      ],
    );
    if (file == null) return null;
    if (!file.path.endsWith('.g1update')) {
      throw const FormatException('Selecciona un archivo .g1update');
    }
    final parent = await getDirectoryPath(
      confirmButtonText: 'Crear carpeta de recuperación aquí',
    );
    if (parent == null) return null;
    // The updater must create this directory exclusively.
    final job = '$parent/G1-${DateTime.now().microsecondsSinceEpoch}';
    return FirmwareUpdate(job, firmware: file.path);
  }

  Future<bool?> confirm(BuildContext context) => showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(
        firmware == null
            ? 'Reanudar actualización G1'
            : 'Actualizar firmware G1',
      ),
      content: SingleChildScrollView(
        child: SelectableText(
          [
            if (firmware != null)
              'Se hará una copia y se escribirá este firmware en el dispositivo:\n$firmware'
            else
              'Se volverá a escribir el paquete guardado. Usa únicamente la carpeta original de esta unidad. Los cambios posteriores a la copia pueden perderse.',
            'Carpeta de recuperación:\n$job',
            'Conecta sólo el FM-1 de destino. Detén la reproducción y espera al autoguardado. Mantén la alimentación y el cable USB hasta terminar la verificación.',
          ].join('\n\n'),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(
            firmware == null ? 'Reanudar y escribir' : 'Instalar firmware',
          ),
        ),
      ],
    ),
  );

  Future<void> start(
    void Function() refresh, {
    Directory? logRoot,
    Future<Process> Function(List<String>)? spawn,
  }) async {
    final args = [
      if (firmware case final path?) ...['update', path] else 'resume',
      job,
    ];
    RandomAccessFile? log;
    void record(String line) {
      if (line.trim().isEmpty) return;
      status = line;
      _recent.add(line);
      if (_recent.length > 12) _recent.removeAt(0);
      // Logging failures must never interrupt the installer or its pipes.
      if (!logError) {
        try {
          log?.writeStringSync('$line\n');
        } on FileSystemException {
          logError = true;
        }
      }
      refresh();
    }

    Future<void> drain(Stream<List<int>> pipe) => pipe
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .forEach(record);

    try {
      final root = logRoot ?? Directory('${Session.root.path}/updates');
      await root.create(recursive: true);
      final dir = await root.createTemp('run-');
      final file = File('${dir.path}/progress.log');
      logPath = file.path;
      log = await file.open(mode: FileMode.write);
      await log.writeString('${DateTime.now().toUtc()} ${jsonEncode(args)}\n');
      await log.flush();
      refresh();
      final child =
          await (spawn?.call(args) ??
              Process.start(
                '$bundle/g1-companion',
                args,
                environment: {'PYTHONUNBUFFERED': '1'},
              ));
      await Future.wait([
        drain(child.stdout),
        drain(child.stderr),
        child.exitCode,
      ]);
      final code = await child.exitCode;
      verified = code == 0;
      record(
        verified
            ? 'Actualización verificada.'
            : 'Actualización sin confirmar (código $code).',
      );
    } catch (error) {
      record('Actualización sin confirmar: $error');
    } finally {
      try {
        await log?.close();
      } on FileSystemException {
        logError = true;
      }
    }
  }
}
