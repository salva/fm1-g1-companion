import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'abi.dart';
import 'catalog.dart';
import 'delivery.dart';
import 'device.dart';
import 'draft_store.dart';
import 'help.dart';
import 'history.dart';
import 'library.dart';
import 'mixer.dart';
import 'pattern_editor.dart';
import 'pocket.dart';
import 'render.dart';
import 'session.dart';
import 'transport.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    runApp(Companion(await Library.open()));
  } catch (_) {
    runApp(
      MaterialApp(
        home: Scaffold(
          body: SafeArea(
            child: Builder(
              builder: (context) => ListView(
                padding: const EdgeInsets.all(24),
                children: [
                  const Text(
                    'No se pudo abrir la biblioteca. Comprueba el almacenamiento y la instalación de la ABI G1 v1.',
                  ),
                  TextButton(
                    onPressed: () => showHelp(context, 'Inicio'),
                    child: const Text('Ayuda y avisos'),
                  ),
                ],
              ),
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
  Library get library => widget.library;
  late final session = Session(library.root);
  final renderer = G1Render();
  late final transport = Transport(
    () => renderer.prepare(library.root, song!.project),
    renderer.cancel,
  );
  List<File> files = [];
  File? current;
  Song? song;
  History? history;
  String origin = '', diagnostic = 'Inicio', message = '', warning = '';
  bool busy = false,
      suspended = false,
      resumePending = false,
      checking = false,
      rendering = false,
      capturing = false;
  int page = 0, layer = 0, section = 1, tool = 0, generation = 0;
  Completer<void>? pickerResume;
  bool get locked => busy || suspended || capturing;
  String take(File f) => f.parent.path.split('-').last;
  String get revision => 'r${(history?.index ?? 0) + 1}';
  String get identity => '${current?.path}:${history?.generation}';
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
    transport.dispose();
    renderer.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && suspended) {
      suspended = false;
      pickerResume?.complete();
      pickerResume = null;
      if (busy || capturing) {
        resumePending = true;
      } else {
        recover();
      }
    } else if (!suspended &&
        [
          AppLifecycleState.paused,
          AppLifecycleState.hidden,
          AppLifecycleState.detached,
        ].contains(state)) {
      generation++;
      suspended = true;
      transport.pause();
      renderer.cancel();
      library.abi.cancel();
      setState(() {
        song = null;
        history = null;
        current = null;
      });
    }
  }

  void guard(int token) {
    if (!mounted || suspended || generation != token) throw AbiError(2);
  }

  Future<T> foreground<T>(Future<T> result) async {
    try {
      return await result;
    } finally {
      if (mounted && suspended) {
        pickerResume = Completer<void>();
        await pickerResume!.future;
      }
    }
  }

  Future<void> task(Future<void> Function() action) async {
    if (locked) return;
    transport.pause();
    setState(() {
      busy = true;
      message = '';
    });
    try {
      await action();
    } on MissingTake {
      diagnostic = 'Copia ausente o modificada';
      message = 'La copia falta o cambió. No se recuperó la sesión. Elige otra copia en Biblioteca.';
    } on AbiError catch (e) {
      diagnostic = 'Operación local · ABI ${e.code}';
      message = '$e';
    } on PlatformException catch (e) {
      diagnostic = 'Audio o entrega';
      message = e.code == 'cancelled'
          ? 'Preparación cancelada.'
          : 'No se completó la operación. Revisa espacio y permisos.';
    } on FormatException {
      diagnostic = 'Registro incompatible';
      message = 'Registro o historial ilegible. Conserva la toma y abre otra copia desde Biblioteca.';
    } catch (_) {
      diagnostic = 'Error local';
      message = 'Operación no confirmada. Reabre la toma y comprueba el espacio disponible.';
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
          checking = false;
          rendering = false;
          warning = session.warning;
        });
        if (resumePending && !suspended) {
          resumePending = false;
          if (song == null) recover(previous: message);
        }
      }
    }
  }

  Future<void> refresh() async {
    final list = await library.entries();
    if (mounted) setState(() => files = list);
  }

  void recover({bool startup = false, String previous = ''}) => task(() async {
    final token = generation;
    diagnostic = 'Recuperación';
    await refresh();
    guard(token);
    final file = session.restore(files);
    if (file != null) {
      await validate(file, restoring: true);
      if (startup) page = 2;
      message =
          history?.recoveryWarning ?? 'Última copia reabierta y validada.';
    }
    if (previous.isNotEmpty) message = previous;
  });
  void bind(Song value) {
    song = value;
    final Data data = value.info['song'];
    final List layers = data['capas'];
    if (!layers.any((l) => l['capa'] == layer)) {
      layer = layers.firstOrNull?['capa'] ?? 0;
    }
    final List parts = data['SONG']['capas_por_parte'];
    section = section.clamp(1, parts.isEmpty ? 1 : parts.length);
    transport.bind(identity, data);
  }

  Future<void> validate(File file, {bool restoring = false}) async {
    final token = generation;
    guard(token);
    if (!restoring) session.save(Stage.checking);
    diagnostic = 'Validación';
    setState(() {
      checking = true;
      message = 'Validando copia privada…';
    });
    await library.verifyTake(file);
    final hash = await library.fingerprint(file);
    guard(token);
    if (restoring && hash != session.digest) throw const MissingTake();
    final original = await library.abi.load(file.path);
    guard(token);
    if (hash != await library.fingerprint(file)) throw const MissingTake();
    guard(token);
    final tree = file.parent.path == library.root.path
        ? null
        : await History.open(library.root, file, hash, original.project);
    guard(token);
    final value = tree == null || tree.index == 0
        ? original
        : await library.abi.load(tree.file.path);
    guard(token);
    if (!restoring) {
      session.save(Stage.idle, selected: file, hash: hash);
      tool = 0;
      layer = 0;
      section = 1;
    }
    current = file;
    origin = original.info['origin'];
    history = tree;
    bind(value);
    diagnostic = 'Copia validada';
    message = tree?.recoveryWarning ?? '';
  }

  void open([File? existing]) => task(() async {
    if (existing == null) {
      diagnostic = Stage.importing.label;
      session.save(Stage.importing);
    }
    final file = existing ?? await foreground(library.pick());
    if (!mounted) return;
    if (file == null) {
      session.save(Stage.idle);
      return;
    }
    await refresh();
    await validate(file);
    page = 2;
  });
  void apply(Song base, Data command, String title) => task(() async {
    if (base != song || history == null) {
      message = 'La revisión cambió. Vuelve a abrir el ajuste.';
      return;
    }
    final tree = history!;
    final token = generation;
    await library.verifyTake(current!);
    guard(token);
    final next = await library.abi.apply(base.project, command);
    guard(token);
    if (listEquals(next.project, base.project)) {
      message = 'Sin cambios.';
      return;
    }
    await tree.commit(next.project, title);
    guard(token);
    final change = (command['changes'] as List?)?.firstOrNull;
    if (change?['op'] == 'move') section = change['to'];
    if (change?['op'] == 'duplicate') section++;
    bind(next);
    diagnostic = 'Revisión guardada';
  });
  void navigate(BuildContext ctx, int direction) => task(() async {
    final tree = history!;
    final token = generation;
    if (direction == 0) {
      if (!await tree.show(ctx)) return;
    } else if (direction < 0) {
      await tree.undo();
    } else {
      await tree.redo();
    }
    guard(token);
    try {
      final next = await library.abi.load(tree.file.path);
      guard(token);
      bind(next);
    } catch (_) {
      song = null;
      history = null;
      rethrow;
    }
  });
  Future<void> deliver(
    File file,
    Stage stage,
    String id, {
    bool share = false,
  }) async {
    session.remember(stage, id);
    session.save(stage);
    diagnostic = stage.label;
    final result = await foreground(
      deliverFile(file, share: share, privateBackup: stage == Stage.backup),
    );
    if (!mounted) return;
    if (!result.toLowerCase().contains('incierto')) session.acknowledge();
    message = result;
  }

  void backup(BuildContext ctx, File file) => task(() async {
    final token = generation;
    if (warning.isNotEmpty) return;
    final confirm = await showDialog<bool>(
      context: ctx,
      builder: (ctx) => AlertDialog(
        title: const Text('Guardar copia privada'),
        content: const SingleChildScrollView(
          child: Text(
            'Contiene la imagen de flash, no sólo música. Elige un destino privado y comprueba la copia antes de desinstalar.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Guardar copia'),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    final check = await library.checkImage(file);
    if (check.error != null) throw ImportError(check.error!);
    guard(token);
    await deliver(file, Stage.backup, take(file));
  });
  void portable(bool midi) => task(() async {
    final value = song!;
    final token = generation;
    await library.verifyTake(current!);
    guard(token);
    final stage = midi ? Stage.midi : Stage.project;
    session.remember(stage, '${take(current!)} · $revision');
    session.save(stage);
    final saved = await foreground(library.export(value, midi));
    if (!mounted) return;
    session.acknowledge();
    message = saved
        ? 'Entregado al selector. Destino sin verificar.'
        : 'Cancelado. Tu copia sigue aquí.';
  });

  void export(BuildContext ctx) => task(() async {
    final token = generation;
    final value = song!;
    final id = '${take(current!)} · $revision';
    final choice = await chooseDelivery(ctx, value, id);
    if (choice == null) return;
    guard(token);
    final ext = choice.split(':').last;
    final share = choice.startsWith('share:');
    final stage = switch (ext) {
      'mid' => Stage.midi,
      'wav' => Stage.wav,
      _ => Stage.project,
    };
    await library.verifyTake(current!);
    guard(token);
    Directory? staging;
    try {
      File file;
      if (ext == 'wav') {
        setState(() {
          rendering = true;
          message = 'Preparando WAV G1…';
        });
        file = await renderer.prepare(library.root, value.project);
        guard(token);
        setState(() {
          rendering = false;
          message = 'WAV preparado.';
        });
      } else {
        final midi = ext == 'mid';
        if (midi ? value.midi.isEmpty : !value.canShareProject) {
          throw AbiError(-6);
        }
        final dir = await library.root.createTemp('delivery-');
        staging = dir;
        final bytes = midi ? value.midi : value.project;
        final tmp = await File('${dir.path}/data.partial')
            .writeAsBytes(bytes, flush: true);
        if (!listEquals(bytes, await tmp.readAsBytes())) throw AbiError(-6);
        file = await tmp.rename(
          '${dir.path}/${midi ? "cancion.mid" : "proyecto.json"}',
        );
        guard(token);
        if (!midi && !(await library.abi.load(file.path)).canShareProject) {
          throw AbiError(-6);
        }
      }
      guard(token);
      await deliver(file, share ? Stage.sharing : stage, id, share: share);
    } finally {
      // Shares have their own verified attachment. Never remove a take or WAV.
      try {
        await staging?.delete(recursive: true);
      } on FileSystemException {
        // A cleanup error does not change the result of the external delivery.
      }
    }
  });

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'G1 Companion',
    debugShowCheckedModeBanner: false,
    theme: pocketTheme(),
    home: Builder(builder: window),
  );

  Widget window(BuildContext ctx) {
    final tree = history;
    final view = MediaQuery.of(ctx);
    final small = view.size.height < 500 || view.textScaler.scale(14) > 22;
    final editing = page == 2 && tool != 0;
    final keyboard = view.viewInsets.bottom > 0;
    final accessible = view.textScaler.scale(14) > 19 || view.size.width < 350;
    final nav = NavigationBar(
      height: accessible ? 64 : 72,
      labelBehavior: accessible
          ? NavigationDestinationLabelBehavior.alwaysHide
          : NavigationDestinationLabelBehavior.alwaysShow,
      selectedIndex: page,
      onDestinationSelected: (i) => setState(() => page = i),
      destinations: const [
        NavigationDestination(
          icon: Icon(Icons.library_music_outlined),
          label: 'Biblioteca',
        ),
        NavigationDestination(icon: Icon(Icons.usb), label: 'Dispositivo'),
        NavigationDestination(icon: Icon(Icons.headphones), label: 'Escucha'),
      ],
    );
    final player = song != null && Platform.isAndroid && !keyboard;
    return PopScope(
      canPop: !capturing && !busy && page == 0,
      onPopInvokedWithResult: (popped, _) {
        if (popped || locked) return;
        setState(() {
          if (editing) {
            tool = 0;
          } else {
            page = 0;
          }
        });
      },
      child: Scaffold(
        resizeToAvoidBottomInset: true,
        appBar: AppBar(
          title: Text(
            ['Biblioteca', 'Dispositivo', editing ? 'Editar' : 'Estudio'][page],
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 21, fontWeight: FontWeight.bold),
          ),
          leading: editing
              ? BackButton(onPressed: () => setState(() => tool = 0))
              : null,
          actions: [
            if (page == 2 && tree != null) ...[
              if (editing && !accessible) ...[
                IconButton(
                  tooltip: 'Deshacer',
                  onPressed: !locked && tree.canUndo
                      ? () => navigate(ctx, -1)
                      : null,
                  icon: const Icon(Icons.undo),
                ),
                IconButton(
                  tooltip: 'Rehacer',
                  onPressed: !locked && tree.canRedo
                      ? () => navigate(ctx, 1)
                      : null,
                  icon: const Icon(Icons.redo),
                ),
              ],
              IconButton(
                tooltip: 'Historial',
                onPressed: locked ? null : () => navigate(ctx, 0),
                icon: const Icon(Icons.history),
              ),
            ],
            if (page == 2 && song != null && Platform.isAndroid)
              IconButton(
                tooltip: 'Exportar',
                onPressed: locked || warning.isNotEmpty
                    ? null
                    : () => export(ctx),
                icon: const Icon(Icons.ios_share),
              ),
            if (!editing || !accessible)
              IconButton(
                tooltip: 'Ayuda y avisos',
                onPressed: () => showHelp(ctx, diagnostic),
                icon: const Icon(Icons.help_outline),
              ),
          ],
        ),
        bottomNavigationBar: keyboard
            ? null
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (player && !small)
                    SafeArea(
                      top: false,
                      bottom: editing,
                      child: TransportBar(
                        transport,
                        enabled: !locked,
                        compact: page != 2 || editing,
                      ),
                    ),
                  if (!editing) nav,
                ],
              ),
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, box) => Column(
              children: [
                if (busy) const LinearProgressIndicator(),
                if (message.isNotEmpty ||
                    warning.isNotEmpty ||
                    checking ||
                    rendering)
                  ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: box.maxHeight * .38),
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Column(
                        children: [
                          if (warning.isNotEmpty)
                            Semantics(liveRegion: true, child: Text(warning)),
                          if (warning.isNotEmpty)
                            TextButton(
                              onPressed: locked
                                  ? null
                                  : () => task(() async {
                                      session.acknowledge();
                                    }),
                              child: const Text('Entendido'),
                            ),
                          if (message.isNotEmpty)
                            Row(
                              children: [
                                Expanded(
                                  child: Semantics(
                                    liveRegion: true,
                                    child: Text(message),
                                  ),
                                ),
                                if (!locked)
                                  IconButton(
                                    tooltip: 'Cerrar aviso',
                                    onPressed: () =>
                                        setState(() => message = ''),
                                    icon: const Icon(Icons.close, size: 18),
                                  ),
                              ],
                            ),
                          if (checking || rendering)
                            TextButton(
                              onPressed: () {
                                generation++;
                                library.abi.cancel();
                                renderer.cancel();
                              },
                              child: Text(
                                rendering
                                    ? 'Cancelar preparación'
                                    : 'Cancelar validación',
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                Expanded(
                  child: IndexedStack(
                    index: page,
                    children: [
                      CatalogView(
                        library: library,
                        files: files,
                        current: current,
                        busy: locked,
                        open: open,
                        refresh: refresh,
                        backup: (f) => backup(ctx, f),
                      ),
                      DeviceView(
                        root: library.root,
                        captured: (file, project) {
                          if (project) {
                            open(file);
                          } else {
                            refresh();
                            setState(() => page = 0);
                          }
                        },
                        onBusy: (value) {
                          if (mounted) {
                            if (value) transport.pause();
                            setState(() => capturing = value);
                            if (!value && resumePending && !suspended) {
                              resumePending = false;
                              scheduleMicrotask(() {
                                if (mounted && !busy) recover();
                              });
                            }
                          }
                        },
                      ),
                      song == null
                          ? ListView(
                              padding: const EdgeInsets.all(24),
                              children: [
                                const Text(
                                  'Abre una toma para escuchar y trabajar con la canción.',
                                ),
                                TextButton(
                                  onPressed: () => setState(() => page = 0),
                                  child: const Text('Ir a Biblioteca'),
                                ),
                              ],
                            )
                          : AbsorbPointer(
                              absorbing: locked,
                              child: studio(ctx, small && player),
                            ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget studio(BuildContext ctx, bool inline) {
    final value = song!;
    final Data d = value.info['song'];
    final List layers = d['capas'];
    final file = current!;
    final title = library
        .take(file)
        .title
        .replaceFirst(RegExp(r'\.(json|zip)$', caseSensitive: false), '');
    final tree = history;
    void submit(Data action, String label) => apply(value, action, label);
    final tag = 'Toma ${take(file)} · $revision';
    final drafts = tree == null ? null : Directory('${tree.file.path}.drafts');
    final controls = <Widget>[
      if (tool == 0 && drafts != null && DraftStore.hasDrafts(drafts))
        const Text(
          'Borrador sin confirmar. Vuelve al mismo ajuste para recuperarlo o descartarlo.',
        ),
      inline
          ? TransportBar(transport, enabled: !locked)
          : const SizedBox.shrink(),
      if (tool == 0) ...[
        Plate(d, title, tag),
        const SizedBox(height: 12),
        if (tree != null)
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilledButton.tonalIcon(
                onPressed: () => setState(() => tool = 1),
                icon: const Icon(Icons.tune),
                label: const Text('Editar'),
              ),
              if (Platform.isAndroid)
                TextButton.icon(
                  onPressed: warning.isEmpty ? () => export(ctx) : null,
                  icon: const Icon(Icons.ios_share),
                  label: const Text('Exportar'),
                ),
            ],
          ),
        if (!Platform.isAndroid)
          Wrap(
            children: [
              TextButton(
                onPressed: warning.isEmpty && value.midi.isNotEmpty
                    ? () => portable(true)
                    : null,
                child: const Text('Exportar MIDI'),
              ),
              TextButton(
                onPressed: warning.isEmpty && value.canShareProject
                    ? () => portable(false)
                    : null,
                child: const Text('Exportar JSON'),
              ),
            ],
          ),
      ] else ...[
        Text(
          '$title · $revision · ${d["modo"]} · ${d["bpm"]} BPM',
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          children: [
            for (final (i, label) in ['Arreglo', 'Patrón', 'Mezcla'].indexed)
              ChoiceChip(
                label: Text(label),
                selected: tool == i + 1,
                showCheckmark: false,
                onSelected: (_) => setState(() => tool = i + 1),
              ),
          ],
        ),
        if (tool > 1 && layers.isNotEmpty)
          DropdownButton<int>(
            isExpanded: true,
            value: layer,
            items: [
              for (final l in layers)
                DropdownMenuItem(
                  value: l['capa'],
                  child: Text(
                    'Capa ${l["capa"]} · ${l["instrumento"] ?? "Desconocido"}',
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: (v) {
              if (v != null) setState(() => layer = v);
            },
          ),
      ],
      if (tool < 2) ...[
        ListenableBuilder(
          listenable: transport,
          builder: (_, _) => Tape(
            data: d,
            layer: layer,
            section: section,
            playingPart: transport.active ? transport.part : null,
            pick: (l, j) => setState(() {
              layer = l;
              section = j;
            }),
            apply: tool == 1 ? submit : null,
          ),
        ),
        if (layer > 0)
          TextButton.icon(
            onPressed: () => showMixerDiagnosis(
              ctx,
              info: d,
              layer: layer,
              section: section,
              openMixer: tree == null ? null : () => setState(() => tool = 3),
            ),
            icon: const Icon(Icons.hearing),
            label: const Text('¿Por qué no suena?'),
          ),
        if (Platform.isAndroid && d['SONG']['activo'] == true)
          TextButton.icon(
            onPressed: () {
              transport.seekPart(section);
              if (!transport.active) transport.toggle();
            },
            icon: const Icon(Icons.play_circle_outline),
            label: Text('Escuchar desde la parte $section'),
          ),
        const SizedBox(height: 8),
        Text(
          '${d["notas_bucle"]} ataques LOOP   ·   ${d["notas_STEP"]} notas STEP',
        ),
        Text('${value.info["attacks"] ?? "—"} ataques MIDI en el arreglo'),
        const Divider(height: 24),
        Text(switch (origin) {
          'project' => 'Proyecto G1 validado',
          'image_checked' => 'Captura G1 verificada',
          _ => 'Origen desconocido',
        }),
        ExpansionTile(
          key: PageStorageKey('origin:${file.path}:$tool'),
          title: const Text('Origen y patrón'),
          children: [
            SelectableText(
              '${file.uri.pathSegments.last} · $tag\nSwing ${d["swing"]} · ${d["ticks_bucle"]} ticks LOOP\n${d["pasos_activos"]} pasos · ${d["ticks_por_paso"]} ticks/paso\nHuella privada SHA-256\n${session.digest}',
              key: const PageStorageKey('fingerprint'),
            ),
          ],
        ),
      ],
      if (tool == 2)
        PatternEditor(
          info: d,
          layer: layer,
          revision: tag,
          apply: submit,
          drafts: drafts,
        ),
      if (tool == 3)
        Mixer(
          drafts: drafts,
          info: d,
          layer: layer,
          section: section,
          revision: tag,
          apply: submit,
        ),
    ];
    return ListView(
      key: PageStorageKey('${file.path}:$tool'),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
      children: controls,
    );
  }
}
