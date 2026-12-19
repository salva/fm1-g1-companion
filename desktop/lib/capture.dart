import 'session.dart';

enum CaptureStage {
  reading('Leyendo el FM-1'),
  publishing('Validando y guardando ZIP'),
  cancelling('Cancelando lectura'),
  checking('Verificando ZIP'),
  converting('Creando proyecto'),
  checkingProject('Reabriendo proyecto');

  const CaptureStage(this.label);
  final String label;
}

/// Keep publication and verification distinct. A failed subprocess can
/// leave a file on disk, but cannot prove ownership or durability of it.
class CaptureJob {
  CaptureJob(this.base, this.withProject);
  final String base;
  final bool withProject;
  String get zip => '$base.zip';
  String get json => '$base.json';
  bool verified = false, ready = false, omitProject = false;
  CaptureStage stage = CaptureStage.reading;
  String? failure;

  Future<void> execute({
    required Future<void> Function() download,
    required void Function() refresh,
    Future<String> Function(List<String>) invoke = run,
  }) async {
    void enter(CaptureStage next) {
      stage = next;
      refresh();
    }

    try {
      await download();
      enter(CaptureStage.checking);
      await invoke(['verify', zip]);
      verified = true;
      if (!withProject || omitProject) return;
      enter(CaptureStage.converting);
      await invoke(['project', zip, json]);
      enter(CaptureStage.checkingProject);
      await invoke(['editor-info', json]);
      ready = true;
    } catch (e) {
      failure = '${stage.label}: $e';
    }
  }
}
