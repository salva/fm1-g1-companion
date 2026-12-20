import 'dart:convert';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/services.dart';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import 'session.dart';
import 'editor.dart';
import 'library.dart';
import 'capture.dart';
import 'capture_recovery.dart';
import 'history.dart';
import 'delivery.dart';
import 'help.dart';
import 'transport.dart';
import 'legacy.dart';

void main(List<String> args) => runApp(
  MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      colorSchemeSeed: const Color(0xff006b60),
      scaffoldBackgroundColor: const Color(0xfff1f2ed),
    ),
    home: Studio(args.firstOrNull),
  ),
);

class Studio extends StatefulWidget {
  const Studio(this.initial, {super.key, this.openSession});
  final String? initial;
  final Session? openSession;
  @override
  State<Studio> createState() => _StudioState();
}

class _StudioState extends State<Studio> with WidgetsBindingObserver {
  Session? session;
  final transport = Transport();
  CaptureJob? job;
  Process? exporting;
  bool cancellingExport = false;
  bool busy = false;
  String? incident;
  double? progress;
  @override
  void initState() {
    super.initState();
    session = widget.openSession;
    if (session case final s?) transport.bind(s.path, s.info, reset: true);
    WidgetsBinding.instance.addObserver(this);
    if (widget.initial != null) {
      work(() => load(File(widget.initial!).absolute.path));
    }
  }

  @override
  Future<AppExitResponse> didRequestAppExit() async {
    if (exporting != null) {
      message('Espera al resultado o cancela la exportación antes de cerrar.');
      return AppExitResponse.cancel;
    }
    if (job case final task?) {
      final phase = task.stage;
      final cancel = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(phase.label),
          content: const Text(
            'Espera al resultado antes de cerrar. Los archivos ya publicados se conservan.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Esperar'),
            ),
            if (phase == CaptureStage.reading || task.canOmit)
              OutlinedButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(
                  phase == CaptureStage.reading
                      ? 'Cancelar lectura'
                      : 'Omitir proyecto',
                ),
              ),
          ],
        ),
      );
      if (mounted && job == task && cancel == true && phase == task.stage) {
        setState(task.cancel);
      }
      return AppExitResponse.cancel;
    }
    transport.stop();
    return AppExitResponse.exit;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    transport.dispose();
    super.dispose();
  }

  void message(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> work(Future<void> Function() action) async {
    if (busy) return;
    final previous = session;
    transport.pause();
    setState(() {
      busy = true;
    });
    try {
      await action();
    } catch (e) {
      incident = job != null
          ? 'transfer'
          : switch (e) {
              FormatException() => 'format',
              FileSystemException() => 'file',
              StateError() => 'revision',
              _ => 'other',
            };
      message('$e');
    } finally {
      if (mounted) {
        if (session case final s?) {
          transport.bind(s.path, s.info, reset: s != previous);
        }
        setState(() {
          busy = false;
          job = null;
          progress = null;
        });
      }
    }
  }

  Future<void> load(String path) async {
    session = await Session.open(path);
  }

  Future<void> recover() async {
    final restored = await recoverSession(context);
    if (restored != null) session = restored;
  }

  Future<void> recoverTransfers() async {
    final path = await recoverCaptures(context);
    if (path != null && mounted) await load(path);
  }

  Future<void> revision({bool redo = false}) async {
    final s = session!;
    final i = await chooseRevision(context, s, redo: redo);
    if (i != null) await s.jump(i);
  }

  Future<void> auditionParent() async {
    final s = session!;
    final other = s.parent!;
    await s.check(other);
    await s.check(s.index);
    if (!mounted) return;
    final selected = await compareProjects(context, s.history[other], s.path);
    if (selected == s.history[other]) await s.jump(other);
  }

  Future<void> choose() async {
    final f = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(
          label: 'Canción o copia',
          extensions: ['json', 'zip', 'bin'],
        ),
      ],
    );
    if (f != null) await load(f.path);
  }

  Future<void> save([bool project = false]) async {
    final s = session!;
    final ext = await chooseDelivery(context, s, project: project);
    if (ext == null) return;
    final dest = await getSaveLocation(
      suggestedName: 'cancion.$ext',
      confirmButtonText: 'Guardar copia',
    );
    if (dest == null) return;
    final file = dest.path.endsWith('.$ext') ? dest.path : '${dest.path}.$ext';
    await s.check(s.index);
    if (project) {
      await run(['save', s.path, file]);
    } else {
      final process = await Process.start(cli, ['export', s.path, file]);
      if (mounted) {
        setState(() {
          exporting = process;
          cancellingExport = false;
        });
      }
      final output = process.stdout.drain<void>();
      final errors = process.stderr
          .transform(const Utf8Decoder(allowMalformed: true))
          .join();
      try {
        final code = await process.exitCode;
        await output;
        final text = (await errors).trim();
        if (code != 0) {
          if (await File(file).exists()) {
            throw Exception('Destino presente sin confirmar: $file. $text');
          }
          throw Exception(
            text.isEmpty ? 'No se publicó la exportación.' : text,
          );
        }
      } finally {
        if (mounted) setState(() => exporting = null);
      }
    }
    try {
      if (project) {
        await s.inspect(file);
      } else {
        await verifyDelivery(File(file), s.info['delivery'], ext == 'wav');
      }
    } catch (e) {
      throw Exception('Archivo publicado, verificación pendiente: $file · $e');
    }
    message('Guardado y reabierto: $file');
  }

  Future<void> capture() async {
    final ports = (jsonDecode(await run(['ports'])) as List)
        .cast<String>()
        .toList();
    if (ports.isEmpty) {
      throw Exception(
        'No se encontró el FM-1. Comprueba el cable USB y el firmware G1.',
      );
    }
    if (!mounted) return;
    final port = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Descargar por USB-MIDI'),
        children: [
          for (final p in ports)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, p),
              child: Text(p),
            ),
        ],
      ),
    );
    if (port == null) return;
    if (ports.where((p) => p == port).length != 1) {
      throw Exception('Puertos indistinguibles. Conecta un solo FM-1.');
    }
    final info = jsonDecode(await run(['info', '--exact', '--port=$port']));
    if (!mounted) return;
    final compatible =
        info['flash_read'] == true &&
        info['protocol'] == 1 &&
        info['size'] == 1048576 &&
        info['page_size'] == 256;
    final withProject = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('FM-1 → Este equipo'),
        content: SingleChildScrollView(
          child: Text(
            [
              port,
              '${info["firmware"]} · ${info["version"] ?? "Versión desconocida"} · Mapa ${info["map"] ?? "desconocido"}',
              if (compatible)
                'Sólo lectura · 1 MiB. Detén la interpretación y espera al autoguardado. Se lee lo guardado; no podemos confirmar cambios en memoria.'
              else
                firstBackupGuide,
            ].join('\n\n'),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          if (compatible) ...[
            OutlinedButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Sólo copia'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Copia + proyecto'),
            ),
          ],
        ],
      ),
    );
    if (withProject == null) return;
    final folder = await getDirectoryPath(
      confirmButtonText: withProject
          ? 'Guardar ZIP y proyecto aquí'
          : 'Guardar ZIP aquí',
    );
    if (folder == null || !mounted) return;
    final base = '$folder/FM-1-${DateTime.now().millisecondsSinceEpoch}';
    final task = CaptureJob(base, withProject);
    setState(() => job = task);
    await task.start(
      port,
      info,
      refresh: () {
        if (mounted) setState(() => progress = task.progress);
      },
    );
    final exists = await File(task.zip).exists();
    if (task.failure != null) incident = 'transfer';
    if (!mounted) return;
    setState(() {
      job = null;
      progress = null;
    });
    final open = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          task.verified
              ? 'Copia verificada'
              : exists
              ? 'Verificación pendiente'
              : 'No hay copia nueva',
        ),
        content: SingleChildScrollView(
          child: SelectableText(
            [
              if (exists) task.zip,
              if (task.ready)
                'Proyecto verificado: ${task.json}'
              else if (task.verified && withProject)
                task.omitProject ? 'Proyecto omitido.' : 'Proyecto sin confirmar. Puedes abrir el ZIP sin volver a descargar.',
              if (task.failure != null) task.failure!,
              if (exists && !task.verified)
                'Comprueba el archivo desde Biblioteca antes de usarlo.',
            ].join('\n\n'),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cerrar'),
          ),
          if (task.verified)
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(task.ready ? 'Abrir proyecto' : 'Abrir ZIP'),
            ),
        ],
      ),
    );
    if (open == true) await load(task.ready ? task.json : task.zip);
  }

  Future<void> simulateSong() async {
    final s = session!;
    final path = await pickBackup(
      'Copia previa G1 · Simular sin escribir',
      zipOnly: true,
    );
    if (path == null) return;
    await s.check(s.index);
    final result = jsonDecode(await run(['simulate-song', path, s.path]));
    final changes = (result['cambios'] as Json).entries
        .where((e) => e.value == true)
        .map((e) => e.key);
    if (!mounted) return;
    await report(
      context,
      'Sólo simulación · Canción r${s.index + 1}',
      [
        '${result["bytes_distintos"]} bytes distintos · ${result["sectores"].length} sectores',
        'Cambios: ${changes.isEmpty ? "ninguno" : changes.join(", ")}',
        'Se preservan: ${result["preservados"].join(", ")}',
        'Se ha comprobado la selección en memoria. No se envían datos al FM-1.',
      ].join('\n\n'),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = session;
    final compact =
        MediaQuery.sizeOf(context).width <
        880 * MediaQuery.textScalerOf(context).scale(14) / 14;
    Widget action(String label, IconData icon, Future<void> Function() task) =>
        compact
        ? IconButton(
            tooltip: label,
            icon: Icon(icon),
            onPressed: busy ? null : () => work(task),
          )
        : TextButton.icon(
            onPressed: busy ? null : () => work(task),
            icon: Icon(icon),
            label: Text(label),
          );
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyO, control: true): () =>
            work(choose),
        if (s != null) ...{
          const SingleActivator(LogicalKeyboardKey.keyS, control: true): () =>
              work(() => save(true)),
          const SingleActivator(LogicalKeyboardKey.keyE, control: true): () =>
              work(save),
          if (s.parent != null)
            const SingleActivator(LogicalKeyboardKey.keyZ, control: true): () =>
                work(() => s.jump(s.parent!)),
          if (s.children.isNotEmpty)
            const SingleActivator(
              LogicalKeyboardKey.keyZ,
              control: true,
              shift: true,
            ): () =>
                work(() => revision(redo: true)),
          const SingleActivator(LogicalKeyboardKey.space): () {
            if (!busy) transport.toggle();
          },
        },
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          body: Column(
            children: [
              Material(
                color: Colors.white,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 10,
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.graphic_eq,
                        color: Color(0xffe05524),
                        size: 30,
                      ),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          'FM-1 Companion',
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      action('Abrir', Icons.folder_open, choose),
                      PopupMenuButton<String>(
                        enabled: !busy,
                        tooltip: 'Biblioteca y copias',
                        icon: const Icon(Icons.library_music_outlined),
                        itemBuilder: (_) => [
                          for (final label in [
                            'Abrir biblioteca',
                            'Recuperar sesión',
                            if (s?.parent != null)
                              'A/B · Revisión anterior y actual',
                            'Recuperar capturas',
                            'Añadir copia',
                            'Verificar copia',
                            'Inspeccionar bucle H1 (.syx)',
                            'Simular restauración',
                            if (s != null) 'Simular sólo canción',
                            'Primera copia de H1',
                            'Diagnóstico',
                            'Créditos',
                          ])
                            PopupMenuItem(value: label, child: Text(label)),
                        ],
                        onSelected: (label) => work(() async {
                          switch (label) {
                            case 'Abrir biblioteca':
                              final path = await browseCatalog(
                                context,
                                onCompare: compareTakeProjects(compareProjects),
                              );
                              if (path != null) await load(path);
                            case 'Recuperar sesión':
                              await recover();
                            case 'A/B · Revisión anterior y actual':
                              await auditionParent();
                            case 'Recuperar capturas':
                              await recoverTransfers();
                            case 'Añadir copia':
                              await collect(context);
                            case 'Verificar copia':
                              await verify(context);
                            case 'Inspeccionar bucle H1 (.syx)':
                              await inspectLegacy(context);
                            case 'Simular restauración':
                              await compare(context);
                            case 'Simular sólo canción':
                              await simulateSong();
                            case 'Primera copia de H1':
                              await report(
                                context,
                                'Preservación inicial',
                                preservationGuide,
                              );
                            case 'Diagnóstico':
                              await showDiagnostic(context, s, incident);
                            case 'Créditos':
                              final text = await run(['credits']);
                              if (context.mounted) {
                                await report(context, 'Motor H1', text);
                              }
                          }
                        }),
                      ),
                      action('Descargar del FM-1', Icons.usb, capture),
                      if (s != null) ...[
                        action(
                          'Guardar copia',
                          Icons.save_outlined,
                          () => save(true),
                        ),
                        action('Exportar', Icons.ios_share, save),
                      ],
                    ],
                  ),
                ),
              ),
              SizedBox(
                height: 3,
                child: busy ? LinearProgressIndicator(value: progress) : null,
              ),
              if (exporting case final process?)
                TextButton(
                  onPressed: cancellingExport
                      ? null
                      : () => setState(
                          () => cancellingExport = process.kill(
                            ProcessSignal.sigint,
                          ),
                        ),
                  child: Text(
                    cancellingExport
                        ? 'Esperando resultado…'
                        : 'Cancelar exportación',
                  ),
                ),
              if (job case final task?)
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Semantics(liveRegion: true, child: Text(task.stage.label)),
                    if (task.stage == CaptureStage.reading)
                      TextButton(
                        onPressed: () => setState(task.cancel),
                        child: Text(
                          'Cancelar lectura · ${((progress ?? 0) * 1024).round()} / 1024 KiB',
                        ),
                      ),
                    if (task.canOmit)
                      TextButton(
                        onPressed: () => setState(task.cancel),
                        child: const Text('Omitir proyecto'),
                      ),
                  ],
                ),
              if (s == null)
                Expanded(
                  child: Center(
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.piano_outlined, size: 80),
                          const Text(
                            'Abre una canción o descarga tu FM-1',
                            style: TextStyle(fontSize: 24),
                          ),
                          const Text(
                            'Proyecto JSON  ·  Copia ZIP  ·  Imagen BIN',
                          ),
                          OutlinedButton.icon(
                            onPressed: busy ? null : () => work(recover),
                            icon: const Icon(Icons.history),
                            label: const Text('Recuperar sesión'),
                          ),
                          TextButton(
                            onPressed: busy
                                ? null
                                : () => work(recoverTransfers),
                            child: const Text('Recuperar capturas'),
                          ),
                        ],
                      ),
                    ),
                  ),
                )
              else ...[
                Container(
                  color: const Color(0xff212824),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 22,
                    vertical: 12,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (compact) TransportBar(transport, enabled: !busy),
                      Row(
                        children: [
                          if (!compact) ...[
                            Expanded(
                              flex: 2,
                              child: TransportBar(transport, enabled: !busy),
                            ),
                            const SizedBox(width: 16),
                          ],
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  s.source.split('/').last,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 18,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                Text(
                                  '${s.info["modo"]} · ${s.info["bpm"]} BPM · ${s.info["compas"]} · H1',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(color: Colors.white70),
                                ),
                              ],
                            ),
                          ),
                          if (!compact)
                            Text(
                              'Revisión ${s.index + 1} · local',
                              style: const TextStyle(color: Colors.white70),
                            ),
                          for (final delta in [-1, 1])
                            IconButton(
                              color: Colors.white,
                              disabledColor: Colors.white30,
                              tooltip: delta < 0 ? 'Deshacer' : 'Rehacer',
                              onPressed:
                                  busy ||
                                      (delta < 0
                                          ? s.parent == null
                                          : s.children.isEmpty)
                                  ? null
                                  : () => work(
                                      () => delta < 0
                                          ? s.jump(s.parent!)
                                          : revision(redo: true),
                                    ),
                              icon: Icon(delta < 0 ? Icons.undo : Icons.redo),
                            ),
                          IconButton(
                            color: Colors.white,
                            tooltip: 'Historial y ramas',
                            onPressed: busy
                                ? null
                                : () => work(() => revision()),
                            icon: const Icon(Icons.history),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: AbsorbPointer(
                    absorbing: busy,
                    child: Editor(
                      s,
                      work,
                      transport: transport,
                      key: ObjectKey(s),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
