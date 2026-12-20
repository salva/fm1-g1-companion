import 'dart:convert';
import 'dart:io';

enum Stage {
  idle('Sin tarea'),
  importing('Importación'),
  checking('Validación'),
  wav('Exportación WAV'),
  backup('Copia privada'),
  sharing('Compartir'),
  midi('Exportación MIDI'),
  project('Exportación JSON');

  const Stage(this.label);
  final String label;
  String get warning => switch (this) {
    idle => '',
    importing => 'Importación interrumpida. Busca la copia privada en Biblioteca antes de repetir.',
    checking =>
      'Validación interrumpida. Vuelve a abrir la copia desde Biblioteca.',
    midi || project || wav || backup || sharing =>
      '$label interrumpida. Destino incierto: compruébalo antes de repetir. No se reenviará automáticamente.',
  };
}

// Only reference files already enumerated in the private library. Never
// construct a file path from checkpoint data or trust a saved validation.
class Session {
  final Directory root;
  Session(this.root);

  File get _record => File('${root.path}/session-v1.json');
  File get _notice => File('${root.path}/delivery-warning-v1.json');
  // An interrupted delivery belongs to its original take, not to whichever
  // take the user next opens. Block further deliveries until acknowledged.
  String get warning {
    if (_notice.existsSync()) {
      try {
        final obj = jsonDecode(_notice.readAsStringSync());
        final kind = Stage.values.byName(obj['stage']);
        return '${kind.warning} · ${obj["id"]}';
      } catch (_) {
        return 'Destino incierto. Revisa las entregas antes de repetir.';
      }
    }
    return stage.warning;
  }

  void remember(Stage kind, String id) {
    if (_notice.existsSync()) return;
    final tmp = File('${_notice.path}.partial');
    tmp.writeAsStringSync(
      jsonEncode({'stage': kind.name, 'id': id}),
      flush: true,
    );
    tmp.renameSync(_notice.path);
  }

  void acknowledge() {
    save(Stage.idle);
    if (_notice.existsSync()) _notice.deleteSync();
  }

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
    if (stage != Stage.idle &&
        stage != Stage.checking &&
        stage != Stage.importing) {
      remember(stage, 'Entrega anterior');
    }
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
