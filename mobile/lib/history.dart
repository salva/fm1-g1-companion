import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:ffi/ffi.dart';
import 'package:material_ui/material_ui.dart';

typedef _Json = Map<String, dynamic>;
const _limit = 4 * 1024 * 1024;
String _hash(List<int> bytes) => sha256.convert(bytes).toString();
Uint8List _encode(Object value) => utf8.encode(jsonEncode(value));
final _id = RegExp(r'^[0-9a-f]{64}$');

void _check(bool ok) {
  if (!ok) throw const FormatException('Historial dañado o toma modificada');
}

FileSystemEntityType _type(String path) =>
    FileSystemEntity.typeSync(path, followLinks: false);

Uint8List _read(File file, [int limit = _limit]) {
  _check(
    _type(file.path) == FileSystemEntityType.file && file.lengthSync() <= limit,
  );
  final bytes = file.readAsBytesSync();
  _check(bytes.length <= limit);
  return bytes;
}

// Synchronous counterpart of Library.fingerprint inside the writer lock.
String _fingerprint(File take) {
  final first = _hash(_read(take));
  if (!take.path.endsWith('.bin')) return first;
  final metadata = File('${take.path.substring(0, take.path.length - 4)}.json');
  if (_type(metadata.path) == FileSystemEntityType.notFound) return first;
  final second = _hash(_read(metadata, 65536));
  return _hash(utf8.encode('BIN+JSON:$first:$second'));
}

void _write(File file, Uint8List bytes) {
  _check(bytes.length <= _limit);
  file.createSync(exclusive: true);
  file.writeAsBytesSync(bytes, flush: true);
  _check(_hash(_read(file)) == _hash(bytes));
}

// POSIX flock is per open description, unlike Dart's process-wide fcntl
// locks. Independent isolates must serialize too. Lock the private sessions
// directory itself; the OS releases it on close or process death.
T _directory<T>(Directory dir, T Function() body, {bool lock = false}) {
  if (_type(dir.path) == FileSystemEntityType.notFound) dir.createSync();
  _check(_type(dir.path) == FileSystemEntityType.directory);
  final libc = DynamicLibrary.process();
  final open = libc
      .lookupFunction<
        Int32 Function(Pointer<Utf8>, Int32),
        int Function(Pointer<Utf8>, int)
      >('open');
  final close = libc.lookupFunction<Int32 Function(Int32), int Function(int)>(
    'close',
  );
  final sync = libc.lookupFunction<Int32 Function(Int32), int Function(int)>(
    'fsync',
  );
  final fd = using((arena) => open(dir.path.toNativeUtf8(allocator: arena), 0));
  if (fd < 0) throw const FileSystemException('No se pudo abrir el historial');
  try {
    if (lock) {
      final flock = libc
          .lookupFunction<Int32 Function(Int32, Int32), int Function(int, int)>(
            'flock',
          );
      if (flock(fd, 2) != 0) {
        throw const FileSystemException('Historial ocupado');
      }
    }
    final result = body();
    // Best effort: some filesystems don't support directory fsync. After
    // manifest rename the publication must be reflected in memory regardless.
    sync(fd);
    return result;
  } finally {
    close(fd);
  }
}

class _Node {
  final String id, action;
  final String? parent;
  _Node(this.id, this.action, this.parent);
}

class _Tree {
  final Map<String, _Node> nodes;
  final List<String> ids;
  final Map<String, String> names, preferred;
  String cursor;
  int generation;
  List<String?> stamps;
  bool damaged;

  _Tree(
    this.nodes,
    this.ids,
    this.names,
    this.preferred,
    this.cursor,
    this.generation,
    this.stamps,
    this.damaged,
  );

  String? get child =>
      preferred[cursor] ??
      ids.reversed.where((id) => nodes[id]!.parent == cursor).firstOrNull;
  String title(String id) => names[id] ?? nodes[id]!.action;

  void select(String id) {
    // Explicit recovery may include more than one unpublished ancestor.
    final missing = <String>[];
    var next = id;
    while (!ids.contains(next)) {
      missing.add(next);
      next = nodes[next]!.parent!;
    }
    ids.addAll(missing.reversed);
    final parent = nodes[id]!.parent;
    if (parent != null) preferred[parent] = id;
    if (nodes[cursor]!.parent == id) preferred[id] = cursor;
    cursor = id;
  }
}

class _Store {
  final Directory root;
  final File take;
  final String takeHash, originalHash, key;
  _Store(this.root, this.take, this.takeHash, this.originalHash, this.key);

  Directory get sessions => Directory('${root.path}/sessions');
  Directory get dir => Directory('${sessions.path}/$key');
  File project(String id) => File('${dir.path}/$id/project.json');
  File _slot(int i) => File('${dir.path}/manifest-$i.json');
  _Json get _identity => {
    'v': 1,
    'take': key,
    'source': takeHash,
    'original': originalHash,
  };

  T locked<T>(T Function() body) => _directory(sessions, () {
    _check(
      _type(take.parent.path) == FileSystemEntityType.directory &&
          _fingerprint(take) == takeHash,
    );
    return _directory(dir, body);
  }, lock: true);

  _Json _record(Uint8List bytes) {
    final data = jsonDecode(utf8.decode(bytes));
    _check(
      data is _Json && _identity.entries.every((e) => data[e.key] == e.value),
    );
    return data as _Json;
  }

  _Node _load(String id) {
    final folder = Directory('${dir.path}/$id');
    _check(
      _id.hasMatch(id) && _type(folder.path) == FileSystemEntityType.directory,
    );
    final bytes = _read(File('${folder.path}/node.json'), 16384);
    _check(_hash(bytes) == id);
    final data = _record(bytes);
    final parent = data['parent'], action = data['action'];
    final hash = _hash(_read(project(id)));
    _check(
      hash == data['project'] &&
          action is String &&
          action.isNotEmpty &&
          (parent == null
              ? hash == originalHash
              : parent is String && _id.hasMatch(parent)),
    );
    return _Node(id, action, parent);
  }

  _Node _add(Uint8List bytes, String action, String? parent) {
    _check(
      bytes.length <= _limit &&
          jsonDecode(utf8.decode(bytes)) is _Json &&
          action.isNotEmpty,
    );
    final hash = _hash(bytes);
    final request = Random.secure();
    final meta = _encode({
      ..._identity,
      'project': hash,
      'action': action,
      'parent': parent,
      'date': DateTime.now().toUtc().toIso8601String(),
      'request': base64Url.encode(
        List.generate(16, (_) => request.nextInt(256)),
      ),
    });
    _check(meta.length <= 16384);
    final id = _hash(meta);
    final temp = dir.createTempSync('.node-');
    _directory(temp, () {
      _write(File('${temp.path}/project.json'), bytes);
      _write(File('${temp.path}/node.json'), meta);
    });
    _directory(dir, () => temp.renameSync('${dir.path}/$id'));
    return _Node(id, action, parent);
  }

  List<Uint8List?> _slots() => List.generate(2, (i) {
    final file = _slot(i);
    if (_type(file.path) == FileSystemEntityType.notFound) return null;
    if (_type(file.path) != FileSystemEntityType.file ||
        file.lengthSync() > _limit) {
      return Uint8List(0);
    }
    return _read(file);
  });
  List<String?> _stamps(List<Uint8List?> slots) => [
    for (final b in slots) b == null ? null : _hash(b),
  ];

  _Tree _restore(
    Uint8List bytes,
    Map<String, _Node> nodes,
    List<String?> stamps,
    int slot,
  ) {
    final data = _record(bytes);
    _check(data.remove('checksum') == _hash(_encode(data)));
    final ids = List<String>.from(data['ids']);
    final names = Map<String, String>.from(data['names']);
    final preferred = Map<String, String>.from(data['redo']);
    final generation = data['generation'];
    // A damaged sibling must not hide a healthy named branch, even if
    // both generations refer to it. Only retain complete paths to the root.
    final seen = <String>{};
    _check(ids.isNotEmpty && ids.toSet().length == ids.length);
    for (final id in ids) {
      final node = nodes[id];
      if (node != null &&
          (id == ids.first
              ? node.parent == null
              : seen.contains(node.parent))) {
        seen.add(id);
      }
    }
    _check(
      generation is int &&
          generation >= 0 &&
          generation % 2 == slot &&
          seen.contains(data['cursor']),
    );
    names.removeWhere((id, _) => !seen.contains(id));
    preferred.removeWhere(
      (id, child) => !seen.contains(child) || nodes[child]!.parent != id,
    );
    return _Tree(
      nodes,
      seen.toList(),
      names,
      preferred,
      data['cursor'],
      generation,
      stamps,
      seen.length != ids.length,
    );
  }

  _Tree open(Uint8List original) => locked(() {
    final nodes = <String, _Node>{};
    var damaged = false;
    for (final entry in dir.listSync(followLinks: false)) {
      final id = entry.path.split('/').last;
      if (id.startsWith('.node-') || id.startsWith('.save-')) {
        entry.deleteSync(recursive: true);
      } else if (_id.hasMatch(id)) {
        try {
          nodes[id] = _load(id);
        } on FormatException {
          damaged = true;
        }
      }
    }
    final slots = _slots(), stamps = _stamps(slots);
    _Tree? tree;
    for (var i = 0; i < 2; i++) {
      final bytes = slots[i];
      if (bytes == null) continue;
      try {
        final candidate = _restore(bytes, nodes, stamps, i);
        if (tree == null || candidate.generation > tree.generation) {
          tree = candidate;
        }
      } on FormatException {
        damaged = true;
      } on TypeError {
        damaged = true;
      }
    }
    if (tree == null) {
      // A crash before the first publication leaves the root on disk. With
      // lost manifests only that root is safe; never infer a cursor by date.
      final roots = nodes.values.where((n) => n.parent == null).toList();
      _check(roots.length == 1 || (nodes.isEmpty && !damaged));
      final first = roots.isEmpty
          ? _add(original, 'Original', null)
          : roots.single;
      nodes[first.id] = first;
      tree = _Tree(
        nodes,
        [first.id],
        {},
        {},
        first.id,
        -1,
        stamps,
        damaged || roots.isNotEmpty,
      );
      _publish(tree);
    }
    // Only offer orphans reachable from the confirmed root. Missing parents,
    // alternate roots and cycles are never selectable.
    final reachable = tree.ids.toSet();
    final children = <String?, List<String>>{};
    for (final n in nodes.values) {
      (children[n.parent] ??= []).add(n.id);
    }
    final queue = tree.ids.toList();
    while (queue.isNotEmpty) {
      for (final child in children[queue.removeLast()] ?? const <String>[]) {
        if (reachable.add(child)) queue.add(child);
      }
    }
    tree.damaged |=
        damaged ||
        reachable.length != nodes.length ||
        (tree.generation > 0 && stamps.contains(null));
    nodes.removeWhere((id, _) => !reachable.contains(id));
    return tree;
  });

  _Tree _publish(_Tree tree) {
    final slot = ++tree.generation % 2;
    final data = {
      ..._identity,
      'generation': tree.generation,
      'ids': tree.ids,
      'cursor': tree.cursor,
      'names': tree.names,
      'redo': tree.preferred,
    };
    final bytes = _encode({...data, 'checksum': _hash(_encode(data))});
    final temp = File('${dir.path}/.save-$slot');
    if (_type(temp.path) == FileSystemEntityType.file) temp.deleteSync();
    _write(temp, bytes);
    tree.stamps[slot] = _hash(bytes);
    temp.renameSync(_slot(slot).path);
    return tree;
  }

  // Mutate an isolate-local copy only. Neither an I/O failure nor a stale
  // writer can advance the in-memory cursor in the calling isolate.
  _Tree update(_Tree tree, {Uint8List? bytes, String? title, String? target}) =>
      locked(() {
        final stamps = _stamps(_slots());
        if (stamps[0] != tree.stamps[0] || stamps[1] != tree.stamps[1]) {
          throw StateError(
            'Otra vista cambió el historial. Vuelve a abrir la toma.',
          );
        }
        _load(tree.cursor);
        if (bytes != null) {
          final node = _add(bytes, title!.trim(), tree.cursor);
          tree.nodes[node.id] = node;
          tree.select(node.id);
        } else {
          var id = target!;
          while (true) {
            final node = _load(id);
            if (tree.ids.contains(id)) break;
            id = node.parent!;
          }
          if (title == null) {
            tree.select(target);
          } else if (title.trim().isEmpty) {
            tree.names.remove(target);
          } else {
            tree.names[target] = title.trim();
          }
        }
        return _publish(tree);
      });
}

class History {
  final _Store _store;
  _Tree _tree;
  History._(this._store, this._tree);

  static Future<History> open(
    Directory root,
    File take,
    String takeHash,
    Uint8List originalProject,
  ) async {
    final folder = take.parent.path.split('/').last;
    final name = take.path.split('/').last;
    _check(
      take.parent.parent.path == root.path &&
          folder.startsWith('take-') &&
          !name.endsWith('.partial') &&
          _id.hasMatch(takeHash),
    );
    final key = _hash(utf8.encode('$folder/$name'));
    return Isolate.run(() {
      _check(originalProject.length <= _limit);
      final store = _Store(root, take, takeHash, _hash(originalProject), key);
      return History._(store, store.open(originalProject));
    });
  }

  File get file => _store.project(_tree.cursor);
  int get index => _tree.ids.indexOf(_tree.cursor);
  int get generation => _tree.generation;
  String get label => _tree.title(_tree.cursor);
  String? get recoveryWarning {
    if (_tree.damaged) {
      return 'Historial incompleto. Se recuperó la revisión r${index + 1}. '
          'Comprueba los cambios antes de continuar.';
    }
    if (_tree.nodes.length > _tree.ids.length) {
      return 'Hay revisiones sin confirmar. Puedes recuperarlas en Historial.';
    }
    return null;
  }

  String? get _parent => _tree.nodes[_tree.cursor]!.parent;
  bool get canUndo => _parent != null;
  bool get canRedo => _tree.child != null;

  Future<void> _update({
    Uint8List? bytes,
    String? title,
    String? target,
  }) async {
    _tree = await Isolate.run(
      () => _store.update(_tree, bytes: bytes, title: title, target: target),
    );
  }

  Future<void> commit(Uint8List project, String title) =>
      _update(bytes: project, title: title);
  Future<void> undo() async {
    if (canUndo) await _update(target: _parent);
  }

  Future<void> redo() async {
    if (canRedo) await _update(target: _tree.child);
  }

  Future<bool> show(BuildContext context) async {
    final before = _tree.cursor;
    await Navigator.of(context)
        .push<void>(MaterialPageRoute(builder: (_) => _HistoryPage(this)));
    return _tree.cursor != before;
  }
}

class _HistoryPage extends StatefulWidget {
  final History history;
  const _HistoryPage(this.history);
  @override
  State<_HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<_HistoryPage> {
  bool busy = false;
  String? error;
  History get history => widget.history;

  Future<void> save(String id, {String? name}) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await history._update(target: id, title: name);
      if (mounted && name == null) Navigator.pop(context);
    } catch (e) {
      error = e is StateError ? e.message : 'No se pudo guardar. Comprueba el espacio y vuelve a abrir la toma.';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> rename(String id) async {
    var value = history._tree.names[id] ?? '';
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Nombre de revisión'),
        scrollable: true,
        content: TextFormField(
          initialValue: value,
          autofocus: true,
          maxLength: 64,
          decoration: const InputDecoration(
            hintText: 'Vacío para quitar el nombre',
          ),
          onChanged: (text) => value = text,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, value),
            child: const Text('Guardar'),
          ),
        ],
      ),
    );
    if (mounted && result != null) await save(id, name: result);
  }

  @override
  Widget build(BuildContext context) {
    final tree = history._tree;
    final numbers = {for (final (i, id) in tree.ids.indexed) id: 'r${i + 1}'};
    final orphans =
        tree.nodes.keys.where((id) => !numbers.containsKey(id)).toList()
          ..sort();
    final all = [...tree.ids, ...orphans];
    String ref(String id) => numbers[id] ?? id.substring(0, 8);
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        appBar: AppBar(title: const Text('Historial')),
        body: SafeArea(
          child: Column(
            children: [
              if (busy) const LinearProgressIndicator(),
              if (error != null || tree.damaged)
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      error ?? 'Historial incompleto. Se muestran las revisiones verificadas.',
                    ),
                  ),
                ),
              Expanded(
                child: ListView.builder(
                  itemCount: all.length,
                  itemBuilder: (context, i) {
                    final id = all[i],
                        node = tree.nodes[id]!,
                        current = id == tree.cursor;
                    final orphan = i >= tree.ids.length;
                    return Column(
                      children: [
                        if (i == tree.ids.length)
                          const ListTile(
                            title: Text('Sin confirmar'),
                            subtitle: Text(
                              'Toca una revisión para recuperarla junto con sus antecesoras.',
                            ),
                          ),
                        ListTile(
                          selected: current,
                          title: Text('${ref(id)} · ${tree.title(id)}'),
                          subtitle: Text(
                            [
                              if (current) 'Actual',
                              if (node.parent != null)
                                'Desde ${ref(node.parent!)}',
                              if (tree.names.containsKey(id)) node.action,
                              if (orphan) 'Recuperar',
                            ].join(' · '),
                          ),
                          onTap: busy || current ? null : () => save(id),
                          trailing: orphan
                              ? null
                              : IconButton(
                                  tooltip: 'Nombrar ${ref(id)}',
                                  onPressed: busy ? null : () => rename(id),
                                  icon: const Icon(Icons.edit_outlined),
                                ),
                        ),
                        const Divider(height: 1),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
