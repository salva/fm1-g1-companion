import 'dart:convert';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/services.dart';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import 'session.dart';
import 'editor.dart';
import 'library.dart';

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
  const Studio(this.initial, {super.key});
  final String? initial;
  @override
  State<Studio> createState() => _StudioState();
}

class _StudioState extends State<Studio> with WidgetsBindingObserver {
  Session? session;
  Process? player, transfer;
  bool busy = false;
  double? progress;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.initial != null) {
      work(() => load(File(widget.initial!).absolute.path));
    }
  }

  @override
  Future<AppExitResponse> didRequestAppExit() async {
    stop();
    transfer?.kill(ProcessSignal.sigint);
    return AppExitResponse.exit;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    stop();
    super.dispose();
  }

  void message(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text(text)));
    }
  }

  void stop() {
    player?.kill();
    player = null;
  }

  Future<void> work(Future<void> Function() action) async {
    if (busy) return;
    setState(() {
      busy = true;
      stop();
    });
    try {
      await action();
    } catch (e) {
      message('$e');
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
          transfer = null;
          progress = null;
        });
      }
    }
  }

  Future<void> load(String path) async {
    session = await Session.open(path);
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

  Future<void> save(String ext) async {
    final dest = await getSaveLocation(
      suggestedName: 'cancion.$ext',
      confirmButtonText: 'Guardar copia',
    );
    if (dest == null) return;
    final file = dest.path.endsWith('.$ext') ? dest.path : '${dest.path}.$ext';
    await run([ext == 'json' ? 'save' : 'export', session!.path, file]);
    message('Guardado: $file');
  }

  Future<void> capture() async {
    final ports = (jsonDecode(await run(['ports'])) as List)
        .cast<String>()
        .where((s) => s.contains('FM-1'))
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
    final folder = await getDirectoryPath(
      confirmButtonText: 'Guardar ZIP y proyecto aquí',
    );
    if (folder == null) return;
    final base = '$folder/FM-1-${DateTime.now().millisecondsSinceEpoch}';
    final p = await Process.start(cli, [
      'capture',
      '$base.zip',
      '$base.json',
      '--port',
      port,
    ]);
    setState(() {
      transfer = p;
      progress = 0;
    });
    final output = p.stdout.drain<void>();
    final errors = StringBuffer();
    await for (final line
        in p.stderr.transform(utf8.decoder).transform(const LineSplitter())) {
      final match = RegExp(r'^(\d+) KiB /').firstMatch(line);
      if (match != null) {
        if (mounted) setState(() => progress = int.parse(match[1]!) / 1024);
      } else {
        errors.writeln(line);
      }
    }
    await output;
    if (await p.exitCode != 0) throw Exception(errors.toString().trim());
    await load('$base.json');
    message('Copia verificada: $base.zip');
  }

  Future<void> play() async {
    final dir = await Directory.systemTemp.createTemp('fm1-');
    try {
      final wav = '${dir.path}/mix.wav';
      await run(['export', session!.path, wav]);
      final p = await Process.start('aplay', ['-q', wav]);
      player = p;
      final errors = p.stderr.transform(utf8.decoder).join();
      p.stdout.drain<void>();
      p.exitCode.then((code) async {
        final text = await errors;
        if (mounted && player == p) {
          setState(() => player = null);
          if (code != 0) message(text);
        }
        await dir.delete(recursive: true);
      });
    } catch (_) {
      await dir.delete(recursive: true);
      rethrow;
    }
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
              work(() => save('json')),
          if (s.index > 0)
            const SingleActivator(LogicalKeyboardKey.keyZ, control: true): () =>
                work(() => s.jump(s.index - 1)),
          if (s.index + 1 < s.history.length)
            const SingleActivator(
              LogicalKeyboardKey.keyZ,
              control: true,
              shift: true,
            ): () =>
                work(() => s.jump(s.index + 1)),
          const SingleActivator(LogicalKeyboardKey.space): () {
            if (!busy) {
              if (player == null) {
                work(play);
              } else {
                setState(stop);
              }
            }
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
                            'Añadir copia',
                            'Verificar copia',
                            'Simular restauración',
                            'Créditos',
                          ])
                            PopupMenuItem(value: label, child: Text(label)),
                        ],
                        onSelected: (label) => work(() async {
                          switch (label) {
                            case 'Abrir biblioteca':
                              final path = await browse(context);
                              if (path != null) await load(path);
                            case 'Añadir copia':
                              await collect(context);
                            case 'Verificar copia':
                              await verify(context);
                            case 'Simular restauración':
                              await compare(context);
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
                          () => save('json'),
                        ),
                        PopupMenuButton<String>(
                          enabled: !busy,
                          tooltip: 'Exportar',
                          onSelected: (ext) => work(() => save(ext)),
                          itemBuilder: (_) => [
                            for (final ext in ['mid', 'wav'])
                              PopupMenuItem(
                                value: ext,
                                child: Text('Exportar ${ext.toUpperCase()}'),
                              ),
                          ],
                          icon: compact ? const Icon(Icons.ios_share) : null,
                          child: compact
                              ? null
                              : const Padding(
                                  padding: EdgeInsets.all(10),
                                  child: Text('Exportar ↗'),
                                ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              SizedBox(
                height: 3,
                child: busy ? LinearProgressIndicator(value: progress) : null,
              ),
              if (transfer != null)
                TextButton(
                  onPressed: () => transfer?.kill(ProcessSignal.sigint),
                  child: Text(
                    'Cancelar descarga · ${(progress! * 100).round()} %',
                  ),
                ),
              if (s == null)
                const Expanded(
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.piano_outlined, size: 80),
                        Text(
                          'Abre una canción o descarga tu FM-1',
                          style: TextStyle(fontSize: 24),
                        ),
                        Text('Proyecto JSON  ·  Copia ZIP  ·  Imagen BIN'),
                      ],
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
                  child: Row(
                    children: [
                      IconButton.filled(
                        style: IconButton.styleFrom(
                          backgroundColor: const Color(0xffff743e),
                          foregroundColor: Colors.black,
                        ),
                        tooltip: player == null ? 'Reproducir' : 'Detener',
                        onPressed: busy
                            ? null
                            : () =>
                                  player == null ? work(play) : setState(stop),
                        icon: Icon(
                          player == null ? Icons.play_arrow : Icons.stop,
                        ),
                      ),
                      const SizedBox(width: 16),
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
                              '${s.info["modo"]}   ·   ${s.info["bpm"]} BPM   ·   ${s.info["compas"]}   ·   ${s.info["duracion_segundos"].toStringAsFixed(1)} s',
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
                                  s.index + delta < 0 ||
                                  s.index + delta >= s.history.length
                              ? null
                              : () => work(() => s.jump(s.index + delta)),
                          icon: Icon(delta < 0 ? Icons.undo : Icons.redo),
                        ),
                      IconButton(
                        color: Colors.white,
                        tooltip: 'Abrir carpeta de revisiones',
                        onPressed: () => Process.run('xdg-open', [s.dir.path]),
                        icon: const Icon(Icons.folder_copy_outlined),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: AbsorbPointer(
                    absorbing: busy,
                    child: Editor(s, work, key: ObjectKey(s)),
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
