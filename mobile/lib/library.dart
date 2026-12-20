import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';

import 'abi.dart';
import 'flash_check.dart';
import 'session.dart';

const _limit = 4 << 20;
String _name(FileSystemEntity f) => f.path.split('/').last;
File _neighbor(File f) =>
    File('${f.path.substring(0, f.path.length - 4)}.json');
FileSystemEntityType _type(FileSystemEntity f) =>
    FileSystemEntity.typeSync(f.path, followLinks: false);

class ImportError extends AbiError {
  final String detail;
  ImportError(this.detail) : super(-4);
  @override
  String toString() => detail;
}

class Take {
  final File file;
  final Map<String, dynamic> receipt;
  final String title;
  final Set<String> collections;
  String status;
  Take(
    this.file, {
    this.receipt = const {},
    String? title,
    this.collections = const {},
    this.status = 'Sin comprobar',
  }) : title = title ?? _name(file);
  String get id => _name(file.parent);
  String get shortId => id.split('-').last;
  String get type =>
      paired ? 'BIN + JSON' : file.path.split('.').last.toUpperCase();
  bool get paired => receipt['pair'] == true;
  String? get hash => receipt['hash'];
  DateTime? get imported => receipt['origin'] == 'Importación'
      ? DateTime.parse(receipt['at']).toLocal()
      : null;
  bool get intact => status == 'Sin cambios';
}

class Library {
  final Directory root;
  final Abi abi;
  Library(this.root, this.abi);
  final _index = <String, Take>{};
  final _flatHashes = <String, String>{};
  Take take(File file) => _index[file.path] ?? Take(file);
  Iterable<File> get missing =>
      _index.values.where((t) => t.status == 'Ausente').map((t) => t.file);

  Future<String> _digest(File file, int limit) async {
    if (_type(file) != FileSystemEntityType.file ||
        await file.length() > limit) {
      throw ImportError('Archivo ausente o demasiado grande.');
    }
    var size = 0;
    return (await sha256
            .bind(
              file.openRead().map((chunk) {
                if ((size += chunk.length) > limit) {
                  throw ImportError('Archivo demasiado grande.');
                }
                return chunk;
              }),
            )
            .single)
        .toString();
  }

  // Preserve v1 single-file hashes. A pair binds both byte streams in order.
  Future<String> fingerprint(File file) async {
    final first = await _digest(file, _limit);
    if (!file.path.endsWith('.bin') ||
        _type(_neighbor(file)) == FileSystemEntityType.notFound) {
      return first;
    }
    final second = await _digest(_neighbor(file), 65536);
    return sha256.convert(utf8.encode('BIN+JSON:$first:$second')).toString();
  }

  static Future<Library> open() async {
    final support = await getApplicationSupportDirectory();
    return Library(
      await Directory('${support.path}/fm1').create(recursive: true),
      Abi(),
    );
  }

  // Receipts are immutable. Only labels change. The in-memory index can be
  // discarded at any time, including halfway through a migration.
  File _record(String id, [String kind = 'receipt']) =>
      File('${root.path}/$kind-$id.json');
  Map<String, dynamic> _read(File f) {
    if (_type(f) != FileSystemEntityType.file || f.lengthSync() > 65536) {
      throw const FormatException();
    }
    return jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
  }

  void _save(File f, Map<String, dynamic> data) {
    final bytes = utf8.encode(jsonEncode(data));
    if (bytes.length > 65536) throw ImportError('Demasiadas colecciones.');
    final tmp = File('${f.path}.partial');
    if (_type(tmp) == FileSystemEntityType.link) throw const FormatException();
    tmp.writeAsBytesSync(bytes, flush: true);
    tmp.renameSync(f.path);
  }

  Map<String, dynamic> _receipt(String id) {
    final data = _read(_record(id));
    final name = data['file'] as String;
    if (data['id'] != id ||
        data['v'] != 1 ||
        name.contains('/') ||
        name == '..' ||
        name == '.' ||
        name.isEmpty ||
        data['origin'] is! String ||
        data['pair'] is! bool ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(data['hash'] as String)) {
      throw const FormatException();
    }
    DateTime.parse(data['at']);
    return data;
  }

  void _register(
    String id,
    File file,
    String hash,
    String origin, {
    String? original,
    String? metadata,
  }) {
    if (_type(_record(id)) != FileSystemEntityType.notFound) {
      throw const MissingTake();
    }
    _save(_record(id), {
      'v': 1,
      'id': id,
      'file': _name(file),
      'hash': hash,
      'origin': origin,
      'at': DateTime.now().toUtc().toIso8601String(),
      'pair': metadata != null,
      'original': original ?? _name(file),
      'metadata': metadata,
    });
  }

  Future<void> _migrate(File f) async {
    final id = _name(f.parent);
    if (_type(_record(id)) != FileSystemEntityType.notFound) return;
    if (id.startsWith('take-v2-') || _record(id, 'labels').existsSync()) {
      throw const MissingTake();
    }
    final session = Session(root);
    String? known;
    try {
      if (session.restore([f]) != null) known = session.digest;
    } catch (_) {
      /* Another occasion or unreadable checkpoint. */
    }
    final hash = known ?? await fingerprint(f);
    if (_type(_record(id)) == FileSystemEntityType.notFound) {
      _register(
        id,
        f,
        hash,
        known == null ? 'Primera lectura local' : 'Referencia de sesión v1',
      );
      // Remember that migration occurred even if the receipt is later lost.
      // Otherwise a changed legacy file could become its own new baseline.
      _save(_record(id, 'labels'), {'collections': <String>[]});
    }
  }

  Future<void> verifyTake(File file) async {
    // Alternate Library implementations may enumerate flat, non-catalog files.
    if (file.parent.path == root.path) {
      if (!(await entries()).any((f) => f.path == file.path)) {
        throw const MissingTake();
      }
      final hash = await fingerprint(file);
      if ((_flatHashes[file.path] ??= hash) != hash) throw const MissingTake();
      return;
    }
    try {
      if (file.parent.parent.path != root.path ||
          _type(file.parent) != FileSystemEntityType.directory) {
        throw const MissingTake();
      }
      final data = _receipt(_name(file.parent));
      if (data['file'] != _name(file) ||
          data['pair'] !=
              (file.path.endsWith('.bin') &&
                  _type(_neighbor(file)) == FileSystemEntityType.file) ||
          await fingerprint(file) != data['hash']) {
        throw const MissingTake();
      }
    } catch (_) {
      throw const MissingTake();
    }
  }

  Future<List<File>> entries() async {
    final index = <String, Take>{};
    final ids = <String>{};
    await for (final e in root.list(followLinks: false)) {
      final name = _name(e);
      if (e is Directory && name.startsWith('take-')) ids.add(name);
      if (e is File &&
          name.startsWith('receipt-take-') &&
          name.endsWith('.json')) {
        ids.add(name.substring(8, name.length - 5));
      }
    }
    for (final id in ids) {
      final dir = Directory('${root.path}/$id');
      File? file;
      try {
        final exists = _type(dir) == FileSystemEntityType.directory;
        final files = exists
            ? await dir
                  .list(followLinks: false)
                  .where((e) => e is File && !e.path.endsWith('.partial'))
                  .cast<File>()
                  .toList()
            : <File>[];
        if (files.isNotEmpty) {
          file = files.firstWhere(
            (e) => e.path.endsWith('.bin'),
            orElse: () => files.first,
          );
        }
        if (_type(_record(id)) == FileSystemEntityType.notFound) {
          if (file == null) continue;
          // Legacy imports always published one file, never infer a pair.
          if (files.length != 1) throw const FormatException();
          await _migrate(file);
        }
        final data = _receipt(id);
        final f = File('${dir.path}/${data['file']}');
        file = f;
        final labels = _record(id, 'labels');
        final meta = labels.existsSync() ? _read(labels) : <String, dynamic>{};
        final t = Take(
          f,
          receipt: data,
          title: meta['title'] ?? data['original'],
          collections: Set<String>.from(meta['collections'] ?? []),
        );
        if (!exists || _type(f) != FileSystemEntityType.file) {
          t.status = 'Ausente';
        } else {
          try {
            await verifyTake(f);
            t.status = 'Sin cambios';
          } on MissingTake {
            t.status = 'Conflicto';
          }
        }
        index[f.path] = t;
      } catch (_) {
        if (file != null) {
          index[file.path] = Take(file, status: 'Registro ilegible');
        }
      }
    }
    _index
      ..clear()
      ..addAll(index);
    return index.values
        .where((t) => t.status != 'Ausente')
        .map((t) => t.file)
        .toList()
      ..sort((a, b) => b.path.compareTo(a.path));
  }

  void label(File file, {String? title, Set<String>? collections}) {
    final t = take(file);
    if (t.hash == null) throw const MissingTake();
    final updated = Take(
      file,
      receipt: t.receipt,
      title: title ?? t.title,
      collections: collections ?? t.collections,
      status: t.status,
    );
    _save(_record(t.id, 'labels'), {
      'title': updated.title,
      'collections': updated.collections.toList(),
    });
    _index[file.path] = updated;
  }

  Future<File?> pick() async {
    final files = await FilePicker.pickFiles();
    if (files.isEmpty) return null;
    final file = files.single;
    return importFile(file.name, file.readAsByteStream());
  }

  Future<void> _copy(File file, Stream<List<int>> stream, int limit) async {
    final sink = await file.open(mode: FileMode.write);
    var size = 0;
    try {
      await for (final chunk in stream) {
        if ((size += chunk.length) > limit) {
          throw ImportError(
            limit == _limit
                ? 'El archivo supera 4 MiB.'
                : 'Los metadatos superan 64 KiB.',
          );
        }
        await sink.writeFrom(chunk);
      }
      await sink.flush();
    } finally {
      await sink.close();
    }
  }

  Future<File> importFile(
    String name,
    Stream<List<int>> input, {
    String? metadata,
    Stream<List<int>>? sidecar,
    Future<bool> Function(FlashCheck)? confirm,
    Take? relocate,
  }) async {
    final ext = name.split('.').last.toLowerCase();
    if (name.length > 1024 ||
        !name.contains('.') ||
        !['bin', 'json', 'zip'].contains(ext) ||
        (metadata == null) != (sidecar == null) ||
        (relocate != null && relocate.paired != (sidecar != null)) ||
        (metadata != null &&
            (metadata.length > 1024 ||
                ext != 'bin' ||
                !metadata.toLowerCase().endsWith('.json')))) {
      throw ImportError('Elige un BIN, ZIP o JSON compatible.');
    }
    final dir = await root.createTemp('pending-');
    final id =
        relocate?.id ??
        'take-v2-${DateTime.now().microsecondsSinceEpoch}-${_name(dir).split('-').last}';
    final dest = Directory('${root.path}/$id');
    final safe = name
        .substring(0, name.lastIndexOf('.'))
        .replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    final filename = relocate == null
        ? '${safe.isEmpty || safe.length > 128 ? 'data' : safe}.$ext'
        : _name(relocate.file);
    final file = File('${dir.path}/$filename');
    try {
      if (!filename.endsWith('.$ext')) throw const MissingTake();
      await _copy(file, input, _limit);
      if (sidecar != null) await _copy(_neighbor(file), sidecar, 65536);
      final hash = await fingerprint(file);
      if (confirm != null && !await confirm(await inspectFlash(file.path))) {
        throw AbiError(2);
      }
      if (hash != await fingerprint(file)) throw const MissingTake();
      Directory? displaced;
      if (relocate != null) {
        if (hash != _receipt(id)['hash'] ||
            _receipt(id)['file'] != filename ||
            dest.parent.path != root.path ||
            relocate.file.parent.path != dest.path) {
          throw const MissingTake();
        }
        if (_type(dest) == FileSystemEntityType.directory) {
          // Never destroy the conflicting bytes.
          displaced = await dest.rename(
            '${root.path}/conflict-$id-${_name(dir)}',
          );
        }
      } else {
        _register(
          id,
          file,
          hash,
          'Importación',
          original: name,
          metadata: metadata,
        );
      }
      try {
        await dir.rename(dest.path);
      } catch (_) {
        if (relocate == null) await _record(id).delete();
        if (displaced != null && !await dest.exists()) {
          await displaced.rename(dest.path);
        }
        rethrow;
      }
      return File('${dest.path}/$filename');
    } finally {
      if (await dir.exists()) await dir.delete(recursive: true);
    }
  }

  Future<FlashCheck> checkImage(File file) async {
    await verifyTake(file);
    final result = await inspectFlash(file.path);
    await verifyTake(file);
    return result;
  }

  Future<bool> sameImage(File a, File b) async {
    final first = await checkImage(a), second = await checkImage(b);
    if (first.digest == null || second.digest == null) throw AbiError(-4);
    return first.digest == second.digest;
  }

  Future<bool> export(Song song, bool midi) async {
    if (midi ? song.midi.isEmpty : !song.canShareProject) throw AbiError(-6);
    final bytes = midi ? song.midi : song.project;
    final dir = await root.createTemp('export-');
    try {
      final name = midi ? 'cancion.mid' : 'proyecto.json';
      final copy = await File('${dir.path}/$name')
          .writeAsBytes(bytes, flush: true);
      return await FilePicker.saveFile(
            fileName: name,
            bytes: await copy.readAsBytes(),
            mimeType: midi ? 'audio/midi' : 'application/json',
          ) !=
          null;
    } finally {
      await dir.delete(recursive: true);
    }
  }
}
