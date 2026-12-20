import 'dart:convert';
import 'dart:io';

enum Stage {
  idle('Sin tarea'),
  importing('Importación'),
  checking('Validación'),
  midi('Exportación MIDI'),
  project('Exportación JSON');

  const Stage(this.label);
  final String label;
  String get warning => switch (this) {
    idle => '',
    importing => 'Importación interrumpida. Busca la copia privada en Biblioteca antes de repetir.',
    checking =>
      'Validación interrumpida. Vuelve a abrir la copia desde Biblioteca.',
    midi || project =>
      '$label interrumpida. Destino incierto: compruébalo antes de repetir. No se reenviará automáticamente.',
  };
}

// Only reference files already enumerated in the private library. Never
// construct a file path from checkpoint data or trust a saved validation.
class Session {
  final Directory root;
  Session(this.root);

  File get _record => File('${root.path}/session-v1.json');
  Stage stage = Stage.idle;
  String? _id;
  String? digest;
  String _key(File file) => file.path.substring(root.path.length + 1);

  File? restore(List<File> entries) {
    if (!_record.existsSync()) return null;
    if (_record.lengthSync() > 8192) throw const FormatException();
    final obj = jsonDecode(_record.readAsStringSync());
    if (obj is! Map ||
        obj['v'] != 1 ||
        !Stage.values.any((s) => s.name == obj['stage'])) {
      throw const FormatException();
    }
    stage = Stage.values.byName(obj['stage']);
    final id = obj['take'], hash = obj['sha256'];
    if (id == null && hash == null) return null;
    if (id is! String ||
        hash is! String ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(hash)) {
      throw const FormatException();
    }
    _id = id;
    digest = hash;
    for (final file in entries) {
      if (_key(file) == id) return file;
    }
    throw const MissingTake();
  }

  // Small synchronous commit: no lifecycle callback can intervene between
  // publication and changing the UI pointer. Keep the prior record on failure.
  void save(Stage next, {File? selected, String? hash}) {
    final id = selected == null ? _id : _key(selected);
    final nextHash = selected == null ? digest : hash!;
    final temp = File('${_record.path}.partial');
    temp.writeAsStringSync(
      jsonEncode({'v': 1, 'stage': next.name, 'take': id, 'sha256': nextHash}),
      flush: true,
    );
    temp.renameSync(_record.path);
    _id = id;
    digest = nextHash;
    stage = next;
  }
}

class MissingTake implements Exception {
  const MissingTake();
}
