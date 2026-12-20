import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:material_ui/material_ui.dart';

/// One private file per form in the caller's immutable revision directory.
/// Only numeric edits are persisted. Identity and original values are hashed.
class DraftStore {
  DraftStore(Directory? directory, Object identity, this.original) {
    if (directory == null || original.isEmpty) return;
    final digest = sha256.convert(
      utf8.encode(jsonEncode([1, identity, original])),
    );
    _file = File('${directory.path}/draft-$digest.json');
  }

  final Map<String, String> original;
  File? _file;
  String? warning;
  static final _name = RegExp(r'^draft-[0-9a-f]{64}\.json$');
  // Keep incomplete numeric input too, including a minus sign or empty text.
  static final _number = RegExp(r'^[+-]?[0-9]{0,16}$');
  static const _failure =
      'No se pudo guardar el borrador privado. Mantén abierta la edición.';

  static Iterable<File> _files(Directory directory) => directory
      .listSync(followLinks: false)
      .whereType<File>()
      .where((f) => _name.hasMatch(f.uri.pathSegments.last));

  static bool hasDrafts(Directory directory) {
    try {
      return directory.existsSync() && _files(directory).isNotEmpty;
    } on FileSystemException {
      return false;
    }
  }

  Map<String, String>? _read() {
    final file = _file;
    if (file == null) return null;
    try {
      if (!file.existsSync()) return null;
      if (file.lengthSync() <= 512) {
        final data = jsonDecode(file.readAsStringSync());
        if (data is Map<String, dynamic> &&
            data.isNotEmpty &&
            data.entries.every(
              (e) =>
                  original.containsKey(e.key) &&
                  e.value is String &&
                  _number.hasMatch(e.value),
            )) {
          return data.cast<String, String>();
        }
      }
    } on FormatException {
      // An interrupted or damaged file must never become an edit.
    } on FileSystemException {
      warning = 'No se pudo leer el borrador privado.';
      return null;
    }
    warning = 'Borrador dañado. Se muestran los valores originales.';
    return null;
  }

  /// A toggle or drag already proposes an edit on entry. Don't recreate a
  /// discarded draft from that gesture: return to the panel instead.
  Future<Map<String, String>?> open(
    BuildContext context,
    String title,
    String revision, {
    bool proposedEdit = false,
  }) async {
    final data = _read();
    if (data == null) return {};
    final recover = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: const Text('Borrador recuperable'),
        content: Text(
          '$title · $revision\nRecupera los valores para revisarlos antes de aplicar. Si te quedas aquí, el borrador se conserva.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Quedarme aquí'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Descartar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Recuperar'),
          ),
        ],
      ),
    );
    if (recover == null) return null;
    if (recover) return data;
    clear();
    return proposedEdit ? null : {};
  }

  // Synchronous, tiny, atomic replacements: no pending debounce or async write
  // can recreate a cancelled form, or race a process interruption.
  void update(Map<String, String> values) {
    final file = _file;
    if (file == null) return;
    final edits = {
      for (final entry in values.entries)
        if (original.containsKey(entry.key) &&
            entry.value != original[entry.key])
          entry.key: entry.value,
    };
    if (edits.isEmpty) {
      clear();
      return;
    }
    if (!edits.values.every(_number.hasMatch)) {
      warning = 'Sólo se guardan números de hasta 16 cifras.';
      return;
    }
    try {
      final dir = file.parent;
      if (!dir.existsSync()) dir.createSync(recursive: true);
      if (!file.existsSync() && _files(dir).length >= 32) {
        warning =
            'Límite de 32 borradores. Descarta uno antes de guardar otro.';
        return;
      }
      final temp = File('${file.path}.tmp');
      temp.writeAsStringSync(jsonEncode(edits));
      temp.renameSync(file.path);
      warning = null;
    } on FileSystemException {
      warning = _failure;
    }
  }

  void clear() {
    final file = _file;
    if (file == null) return;
    try {
      if (file.existsSync()) file.deleteSync();
      final temp = File('${file.path}.tmp');
      if (temp.existsSync()) temp.deleteSync();
      warning = null;
    } on FileSystemException {
      warning = 'No se pudo eliminar el borrador privado.';
    }
  }
}
