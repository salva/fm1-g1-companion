import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

typedef Json = Map<String, dynamic>;

final bundle = File(Platform.resolvedExecutable).parent.path;
final cli = '$bundle/g1-core';

Future<String> run(List<String> args) async {
  final result = await Process.run(cli, args);
  if (result.exitCode != 0) throw Exception(result.stderr.toString().trim());
  return result.stdout as String;
}

// Each successful command creates a new, recoverable revision. Never use
// the user's original as a mutable working file.
class Session {
  Session(this.source, this.dir, {this.invoke = run});
  final Future<String> Function(List<String>) invoke;
  final String source;
  final Directory dir;
  final history = <String>[];
  final revisions = <Json>[];
  int index = -1, generation = 0;
  int? get parent => index < 0 ? null : revisions[index]['parent'];
  List<int> get children => [
    for (final (i, node) in revisions.indexed)
      if (node['parent'] == index) i,
  ];
  static Directory get root =>
      Directory('${Platform.environment['HOME']!}/.local/share/g1-companion');
  File get head => File('${dir.path}/session.v1');
  File get tree => File('${dir.path}/branches.v1');
  bool rebuilt = false;
  static final fileName = RegExp(r'^\d{5,}\.json$');
  Json info = {};
  String get path => history[index];
  Json get music => info['music'];
  bool effectiveLayer(int id) =>
      music['layers_enabled'] == true &&
      (info['capas'] as List?)
              ?.where((l) => l['capa'] == id)
              .firstOrNull?['efectiva'] !=
          false;
  Iterable<int> get solos => (music['layers'] as List)
      .where((l) => l['solo'] == true && effectiveLayer(l['id']))
      .map((l) => l['id'] as int);

  static Future<Session> open(String source) async {
    await root.create(recursive: true);
    final session = Session(source, await root.createTemp('session-'));
    await session.append(
      source.endsWith('.json') ? 'save' : 'project',
      source,
      [],
    );
    return session;
  }

  Future<Json> inspect(String file) async =>
      jsonDecode(await invoke(['editor-info', file]));

  static Future<String> fingerprint(String path) async {
    final file = File(path);
    if (await file.length() > 4 * 1024 * 1024) {
      throw const FormatException('Proyecto demasiado grande');
    }
    return (await sha256.bind(file.openRead()).first).toString();
  }

  Future<void> check(int i) async {
    if (await fingerprint(history[i]) != revisions[i]['sha256']) {
      throw StateError(
        'La revisión ${i + 1} ha cambiado en disco. Abre otra revisión o guarda una variante.',
      );
    }
  }

  static Future<Session> readDirectory(
    Directory dir, {
    Future<String> Function(List<String>) invoke = run,
  }) async {
    final file = File('${dir.path}/session.v1');
    try {
      return _parse(dir, invoke, jsonDecode(await file.readAsString()));
    } catch (_) {
      final branches = File('${dir.path}/branches.v1');
      if (!await branches.exists()) rethrow;
      return _parse(dir, invoke, jsonDecode(await branches.readAsString()))
        ..rebuilt = true;
    }
  }

  static Session _parse(
    Directory dir,
    Future<String> Function(List<String>) invoke,
    Json data,
  ) {
    if (data['v'] != 1) throw const FormatException('Sesión incompatible');
    final s = Session(data['source'], dir, invoke: invoke);
    final names = <String>{};
    for (final Json item in data['revisions']) {
      final String name = item['file'];
      final int? parent = item['parent'];
      if (!fileName.hasMatch(name) ||
          !names.add(name) ||
          (parent != null && (parent < 0 || parent >= s.history.length))) {
        throw const FormatException('Árbol de revisiones incoherente');
      }
      s.history.add('${dir.path}/$name');
      s.revisions.add(item);
    }
    s.index = data['active'];
    s.generation = data['generation'];
    if (s.index < 0 || s.index >= s.history.length || s.generation < 1) {
      throw const FormatException('Revisión activa desconocida');
    }
    return s;
  }

  // Serialize writers, including separate processes reopening the same tree.
  Future<void> _locked(Future<void> Function() body) async {
    final lock = await File('${dir.path}/writer.lock')
        .open(mode: FileMode.append);
    try {
      await lock.lock(FileLock.exclusive);
      final current = await head.exists() || await tree.exists()
          ? await readDirectory(dir)
          : null;
      if ((current?.generation ?? 0) != generation ||
          (current?.rebuilt ?? false) != rebuilt) {
        throw StateError(
          'Otra ventana modificó la sesión. Vuelve a abrirla desde Sesiones.',
        );
      }
      await body();
    } finally {
      await lock.close();
    }
  }

  Future<void> _commit(int active, Json inspected, [Json? node]) async {
    final pending = File('${head.path}.tmp');
    await pending.writeAsString(
      jsonEncode({
        'v': 1,
        'generation': generation + 1,
        'active': active,
        'source': source,
        'revisions': [...revisions, ?node],
      }),
      flush: true,
    );
    // The branch record is independent of navigation. If the head is lost,
    // offer the tree at the last edit; never infer a parent from file names.
    if (node != null || !await tree.exists()) {
      final copy = File('${tree.path}.tmp');
      await copy.writeAsString(await pending.readAsString(), flush: true);
      await copy.rename(tree.path);
    }
    await pending.rename(head.path);
    rebuilt = false;
    if (node != null) {
      revisions.add(node);
      history.add('${dir.path}/${node["file"]}');
    }
    generation++;
    index = active;
    info = inspected;
  }

  Future<void> jump(int i) => _locked(() async {
    await check(i);
    final inspected = await inspect(history[i]);
    await check(i);
    await _commit(i, inspected);
  });

  Future<void> append(String command, String input, List<String> args) =>
      _locked(() async {
        if (index >= 0) {
          if (path != input) throw StateError('La revisión activa ha cambiado');
          await check(index);
        }
        int serial = history.length;
        String name, out;
        do {
          name = '${(serial++).toString().padLeft(5, '0')}.json';
          out = '${dir.path}/$name';
        } while (await File(out).exists());
        await invoke([command, input, out, ...args]);
        if (index >= 0) await check(index);
        final hash = await fingerprint(out);
        final inspected = await inspect(out);
        if (hash != await fingerprint(out)) {
          throw StateError('Proyecto modificado al guardar');
        }
        await _commit(history.length, inspected, {
          'file': name,
          'sha256': hash,
          'parent': index < 0 ? null : index,
          'time': DateTime.now().toUtc().toIso8601String(),
          'action': command == 'revise'
              ? jsonDecode(args.single)[0]['op']
              : command,
        });
      });

  Future<void> edit(String op, List<String> args) => append(op, path, args);
  Future<void> revise(Json change) => edit('revise', [
    jsonEncode([change]),
  ]);
}
