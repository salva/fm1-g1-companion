import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'abi.dart';
import 'help.dart';
import 'library.dart';
import 'session.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    runApp(Companion(await Library.open()));
  } catch (_) {
    runApp(
      const MaterialApp(
        home: Scaffold(
          body: SafeArea(
            child: Text(
              'No se pudo abrir la biblioteca. Comprueba el almacenamiento y la instalación de la ABI FM-1 v1.',
            ),
          ),
        ),
      ),
    );
  }
}

class Companion extends StatefulWidget {
  final Library library;
  const Companion(this.library, {super.key});
  @override
  State<Companion> createState() => _CompanionState();
}

class _CompanionState extends State<Companion> with WidgetsBindingObserver {
  int page = 0;
  bool busy = false, loading = false;
  String message = '', filter = '';
  List<File> files = [];
  File? current;
  Song? song;
  Library get library => widget.library;
  late Session session;
  bool suspended = false, resumePending = false;
  Completer<void>? pickerResume;
  int generation = 0;
  String warning = '', diagnostic = 'Inicio';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    recover(startup: true);
  }

  @override
  void dispose() {
    generation++;
    WidgetsBinding.instance.removeObserver(this);
    pickerResume?.complete();
    library.abi.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && suspended) {
      suspended = false;
      pickerResume?.complete();
      pickerResume = null;
      if (busy) {
        resumePending = true;
      } else {
        recover();
      }
    } else if (!suspended &&
        (state == AppLifecycleState.hidden ||
            state == AppLifecycleState.paused ||
            state == AppLifecycleState.detached)) {
      suspended = true;
      generation++;
      library.abi.cancel();
      setState(() {
        song = null;
        current = null;
      });
    }
  }

  void recover({bool startup = false, String previous = ''}) => task(() async {
    message = '';
    session = Session(library.root);
    diagnostic = 'Recuperación';
    await refresh();
    if (!mounted || suspended) return;
    File? file;
    try {
      file = session.restore(files);
    } finally {
      warning = session.stage.warning;
    }
    if (file != null) {
      await validate(file, restoring: true);
      if (startup) page = 2;
      message = 'Última copia reabierta y validada.';
    }
    if (previous.isNotEmpty) message = '$previous $message';
  }, clear: false);

  Future<void> validate(File file, {bool restoring = false}) async {
    final token = generation;
    void check() {
      if (!mounted || suspended || token != generation) throw AbiError(2);
    }

    check();
    if (!restoring) session.save(Stage.checking);
    diagnostic = restoring ? 'Recuperación' : 'Validación';
    setState(() {
      loading = true;
      message = 'Validando copia privada…';
    });
    final hash = await library.fingerprint(file);
    check();
    if (restoring && hash != session.digest) throw const MissingTake();
    final result = await library.abi.load(file.path);
    check();
    if (hash != await library.fingerprint(file)) throw const MissingTake();
    check();
    if (!restoring) session.save(Stage.idle, selected: file, hash: hash);
    current = file;
    song = result;
    diagnostic = 'Copia validada';
    message = '';
  }

  Future<void> refresh() async {
    files = await library.entries();
  }

  // Android may deliver the picker result before Activity.onResume.
  Future<T> pickInForeground<T>(Future<T> result) async {
    try {
      return await result;
    } finally {
      if (mounted && suspended) {
        pickerResume = Completer<void>();
        await pickerResume!.future;
      }
    }
  }

  Future<void> task(Future<void> Function() action, {bool clear = true}) async {
    if (busy || suspended) return;
    setState(() {
      busy = true;
      if (clear) {
        message = '';
        warning = '';
      }
    });
    try {
      await action();
    } on AbiError catch (e) {
      diagnostic += ' · ABI ${e.code}';
      message = '$e Comprueba la copia en Biblioteca y vuelve a abrirla.';
    } on MissingTake {
      diagnostic = 'Copia ausente o modificada';
      message = 'La copia falta o cambió. No se recuperó la sesión. Elige otra copia en Biblioteca.';
    } on FormatException {
      diagnostic = 'Registro de sesión ilegible';
      message = 'Sesión dañada. Las copias siguen en Biblioteca. Abre una para iniciar otra sesión.';
    } catch (_) {
      diagnostic += ' · error local';
      message = 'No se pudo completar la operación. Comprueba espacio y permisos. Revisa el destino antes de reintentar.';
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
          loading = false;
        });
        if (resumePending && !suspended) {
          resumePending = false;
          if (song == null) recover(previous: message);
        }
      }
    }
  }

  void open([File? existing]) => task(() async {
    if (existing == null) {
      diagnostic = Stage.importing.label;
      session.save(Stage.importing);
    }
    final file = existing ?? await pickInForeground(library.pick());
    if (!mounted) return;
    if (file == null) {
      session.save(Stage.idle);
      return;
    }
    if (existing == null) await refresh();
    if (!mounted || suspended) return;
    await validate(file);
    page = 2;
  });

  void save(bool midi) => task(() async {
    final stage = midi ? Stage.midi : Stage.project;
    diagnostic = stage.label;
    session.save(stage);
    final saved = await pickInForeground(library.export(song!, midi));
    if (!mounted) return;
    session.save(Stage.idle);
    message = saved
        ? 'Entregado al selector. Destino sin verificar.'
        : 'Exportación cancelada. Se conserva la copia privada.';
  });

  String name(File f) => f.path.split('/').last;
  String take(File f) => f.parent.path.split('-').last;

  @override
  Widget build(BuildContext context) => MaterialApp(
    theme: ThemeData(
      colorSchemeSeed: const Color(0xff00695c),
      scaffoldBackgroundColor: const Color(0xffeff1ed),
    ),
    home: Scaffold(
      bottomNavigationBar: NavigationBar(
        selectedIndex: page,
        onDestinationSelected: (i) => setState(() => page = i),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.library_music),
            label: 'Biblioteca',
          ),
          NavigationDestination(icon: Icon(Icons.usb), label: 'Dispositivo'),
          NavigationDestination(icon: Icon(Icons.headphones), label: 'Escucha'),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'FM-1 · Prototipo local',
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                  ),
                ),
                Builder(
                  builder: (context) => IconButton(
                    tooltip: 'Ayuda y avisos',
                    onPressed: () => showHelp(context, diagnostic),
                    icon: const Icon(Icons.help_outline),
                  ),
                ),
              ],
            ),
            if (warning.isNotEmpty)
              Semantics(liveRegion: true, child: Text(warning)),
            if (warning.isNotEmpty)
              TextButton(
                onPressed: busy
                    ? null
                    : () => task(() async {
                        session.save(Stage.idle);
                      }),
                child: const Text('Entendido'),
              ),
            if (busy) const LinearProgressIndicator(),
            if (message.isNotEmpty)
              Semantics(liveRegion: true, child: Text(message)),
            if (loading)
              OutlinedButton(
                onPressed: () {
                  generation++;
                  library.abi.cancel();
                },
                child: const Text('Cancelar validación'),
              ),
            if (page == 0) ...[
              const Text(
                'Proyecto JSON o captura ZIP. BIN se importa sin referencia externa. Máximo 4 MiB. Se guarda una copia privada antes de validar.',
              ),
              FilledButton(
                onPressed: busy ? null : () => open(),
                child: const Text('Importar'),
              ),
              TextFormField(
                initialValue: filter,
                onChanged: (s) => setState(() => filter = s),
                decoration: const InputDecoration(labelText: 'Buscar copias'),
              ),
              for (final f in files.where(
                (f) => name(f).toLowerCase().contains(filter.toLowerCase()),
              ))
                ListTile(
                  title: Text(name(f)),
                  subtitle: Text('Toma ${take(f)} · Abrir y validar'),
                  enabled: !busy,
                  onTap: () => open(f),
                ),
            ] else if (page == 1) ...[
              const Text(
                'USB no disponible en este prototipo. Para consultar una copia existente vuelve a Biblioteca.',
              ),
              const Text(
                'Primera copia: no actualices el firmware ni reinicies el FM-1 antes de preservar el original.',
              ),
            ] else if (song == null) ...[
              const Text(
                'Audio pendiente de validación. Abre una copia para consultar y exportar el arreglo.',
              ),
              TextButton(
                onPressed: () => setState(() => page = 0),
                child: const Text('Ir a Biblioteca'),
              ),
            ] else
              ...details(song!.info),
          ],
        ),
      ),
    ),
  );

  List<Widget> details(Map<String, dynamic> info) {
    final data = info['song'];
    final parts = data['SONG']['capas_por_parte'] as List;
    return [
      Text('${name(current!)} · ${take(current!)}'),
      Text(switch (info['origin']) {
        'project' => 'Proyecto H1 validado',
        'image_checked' => 'Imagen con integridad comprobada',
        _ => 'Imagen sin referencia',
      }),
      Text(
        '${data['modo']} · ${data['bpm']} BPM · ${data['compas']} · ${data['duracion_segundos'].toStringAsFixed(2)} s',
      ),
      const Text('Audio pendiente de validación.'),
      Text(
        data['SONG']['activo'] ? 'SONG activo' : 'Una vuelta · SONG inactivo',
      ),
      for (final (i, ids) in parts.indexed)
        Text('Parte ${i + 1} · Capas: ${ids.isEmpty ? "—" : ids.join(", ")}'),
      for (final layer in data['capas'])
        Text(
          'Capa ${layer['capa']} · ${layer['instrumento'] ?? "Desconocido"} · ${layer['notas']} notas',
        ),
      Text(
        'MIDI tipo 1 · 96 PPQ · ${info['tracks']} pistas · ${info['attacks']} ataques. Sin timbres ni efectos H1. Puede redondear tiempos y repetir canales tras 15 pistas musicales.',
      ),
      FilledButton(
        onPressed: busy || warning.isNotEmpty ? null : () => save(true),
        child: const Text('Exportar MIDI'),
      ),
      const Text(
        'El proyecto incluye componentes y ajustes H1 y conserva campos adicionales del JSON. Revisa su contenido antes de compartir.',
      ),
      OutlinedButton(
        onPressed: busy || warning.isNotEmpty ? null : () => save(false),
        child: const Text('Exportar JSON'),
      ),
    ];
  }
}
