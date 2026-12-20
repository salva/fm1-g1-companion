import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import 'h1_audio.dart';
import 'session.dart';

part 'project_comparison.dart';

enum TransportState {
  stopped('Detenido'),
  preparing('Preparando…'),
  playing('Reproduciendo'),
  paused('Pausa'),
  finished('Fin'),
  failed('Error');

  const TransportState(this.label);
  final String label;
}

int _length(Json info) =>
    ((info['duracion_segundos'] as num) * sampleRate).round();

String _time(int frames) {
  final tenths = frames * 10 ~/ sampleRate;
  String two(int value) => value.toString().padLeft(2, '0');
  return '${two(tenths ~/ 600)}:${two(tenths ~/ 10 % 60)}.${tenths % 10}';
}

/// Positions and half-open ranges use stereo sample frames throughout.
class Transport extends ChangeNotifier {
  Transport({this.command = run, this.open = startPlayer});

  final Future<String> Function(List<String>) command;
  final Future<Process> Function() open;
  H1Audio? _audio;
  String? _path;
  Playback? _playback;
  Timer? _timer;
  int _position = 0, _frames = 0, _parts = 1;
  (int, int)? _interval;
  TransportState _state = TransportState.stopped;
  String? _error;

  TransportState get state => _state;
  String? get error => _error;
  int get position => _playback?.position ?? _position;
  int get frames => _frames;
  int get parts => _parts;
  int get part => frames == 0 ? 1 : min(parts, position * parts ~/ frames + 1);
  (int, int)? get interval => _interval;
  bool get active => _playback != null;

  void bind(String path, Json info, {bool reset = false}) {
    if (!reset && _path == path) return;
    _interrupt();
    _audio?.dispose();
    _audio = null;
    _path = path;
    _frames = _length(info);
    final passes = info['SONG']?['capas_por_parte'] as List?;
    _parts = max(1, passes?.length ?? 1);
    _position = reset ? 0 : min(_position, frames);
    _interval = null;
    _set(TransportState.stopped);
  }

  void _set(TransportState value, [String? error]) {
    _state = value;
    _error = error;
    notifyListeners();
  }

  void _interrupt() {
    _position = position;
    _timer?.cancel();
    _playback?.cancel();
    _playback = null;
  }

  void pause() {
    if (!active) return;
    _interrupt();
    _set(TransportState.paused);
  }

  void stop() {
    _interrupt();
    _position = 0;
    _set(TransportState.stopped);
  }

  void seek(int frame) {
    final resume = active;
    _interrupt();
    final range = interval;
    _position = frame.clamp(0, frames);
    if (range != null && (_position < range.$1 || _position >= range.$2)) {
      _interval = null;
    }
    if (resume && _position < frames) {
      unawaited(play());
    } else {
      _set(
        _position == frames ? TransportState.finished : TransportState.paused,
      );
    }
  }

  void seekPart(int oneBased) => seek(_partStart(oneBased.clamp(1, parts)));

  int _partStart(int oneBased) =>
      ((oneBased - 1) * frames + parts - 1) ~/ parts;

  void repeat((int, int)? range) {
    if (range != null &&
        (range.$1 < 0 || range.$2 > frames || range.$1 >= range.$2)) {
      throw ArgumentError.value(range);
    }
    _interval = range;
    seek(range?.$1 ?? position);
  }

  void toggle() {
    if (active) {
      pause();
    } else {
      unawaited(play());
    }
  }

  Future<void> play() async {
    if (active || frames == 0) return;
    final range = interval;
    final end = range?.$2 ?? frames;
    final from = range?.$1 ?? 0;
    if (_position >= end || _position < from) _position = from;
    final job = _playback = Playback(_position, end, range?.$1, open);
    final audio = _audio ??= H1Audio(_path!, frames, command);
    _set(TransportState.preparing);
    var ready = false;
    try {
      final (file, offset) = await audio.rendered;
      if (job != _playback) return;
      ready = true;
      await job.play(file, offset, () {
        _timer = Timer.periodic(
          const Duration(milliseconds: 50),
          (_) => notifyListeners(),
        );
        _set(TransportState.playing);
      });
      if (job != _playback) return;
      _interrupt();
      _position = end;
      _set(TransportState.finished);
    } catch (e) {
      if (!ready && audio == _audio) {
        audio.dispose();
        _audio = null;
      }
      if (job != _playback) return;
      _interrupt();
      _set(
        TransportState.failed,
        ready
            ? 'Sin salida. Comprueba ALSA y aplay o exporta WAV. $e'
            : 'No se pudo preparar el audio H1. $e',
      );
    }
  }

  @override
  void dispose() {
    _interrupt();
    _audio?.dispose();
    super.dispose();
  }
}

class TransportBar extends StatelessWidget {
  const TransportBar(this.transport, {super.key, this.enabled = true});
  final Transport transport;
  final bool enabled;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: transport,
    builder: (context, _) {
      final t = transport;
      final on = enabled && t.frames > 0;
      final preparing = t.state == TransportState.preparing;
      final range = t.interval;
      final buttons = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton.filled(
            style: IconButton.styleFrom(
              foregroundColor: Colors.black,
              backgroundColor: const Color(0xffff7847),
            ),
            tooltip: preparing
                ? 'Cancelar preparación'
                : t.active
                ? 'Pausa'
                : 'Reproducir',
            onPressed: on ? t.toggle : null,
            icon: Icon(
              preparing
                  ? Icons.close
                  : t.active
                  ? Icons.pause
                  : Icons.play_arrow,
            ),
          ),
          IconButton(
            tooltip: 'Detener',
            color: Colors.white,
            onPressed: on ? t.stop : null,
            icon: const Icon(Icons.stop),
          ),
          IconButton(
            tooltip: range == null ? 'Repetir escucha' : 'Quitar repetición',
            color: range == null ? Colors.white : const Color(0xffff7847),
            onPressed: !on
                ? null
                : range == null
                ? () => _chooseRange(context, t)
                : () => t.repeat(null),
            icon: Icon(range == null ? Icons.repeat : Icons.repeat_on),
          ),
        ],
      );
      final clock = PopupMenuButton<int>(
        enabled: on,
        tooltip: 'Ir al inicio o a una parte',
        onSelected: t.seekPart,
        itemBuilder: (_) => [
          for (int i = 1; i <= t.parts; i++)
            PopupMenuItem(
              value: i,
              child: Text(
                '${i == 1 ? 'Inicio · ' : ''}Parte $i · ${_time(t._partStart(i))}',
              ),
            ),
        ],
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('${_time(t.position)} / ${_time(t.frames)}'),
            Semantics(
              liveRegion: true,
              child: Text('${t.state.label} · ${t.part}/${t.parts} ▾'),
            ),
          ],
        ),
      );
      return DefaultTextStyle(
        style: const TextStyle(
          color: Colors.white,
          fontSize: 13,
          fontFeatures: [FontFeature.tabularFigures()],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            LayoutBuilder(
              builder: (context, box) {
                final ruler = _Ruler(t, enabled: on);
                final width = MediaQuery.textScalerOf(context).scale(13) * 13;
                if (box.maxWidth < 270 + width) {
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [buttons, clock],
                      ),
                      ruler,
                    ],
                  );
                }
                return Row(
                  children: [
                    buttons,
                    Expanded(child: ruler),
                    clock,
                  ],
                );
              },
            ),
            if (range != null)
              Text('Repetir · ${_time(range.$1)} – ${_time(range.$2)}'),
            if (t.error case final error?)
              Semantics(
                liveRegion: true,
                child: TextButton(
                  style: TextButton.styleFrom(
                    foregroundColor: const Color(0xffffac91),
                  ),
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (context) => AlertDialog(
                      title: const Text('Error de escucha'),
                      content: SingleChildScrollView(
                        child: SelectableText(error),
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(context),
                          child: const Text('Cerrar'),
                        ),
                      ],
                    ),
                  ),
                  child: Text(
                    '$error · Detalles',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
          ],
        ),
      );
    },
  );
}

class _Ruler extends StatefulWidget {
  const _Ruler(this.transport, {required this.enabled});
  final Transport transport;
  final bool enabled;

  @override
  State<_Ruler> createState() => _RulerState();
}

class _RulerState extends State<_Ruler> {
  double? preview;

  @override
  Widget build(BuildContext context) {
    final t = widget.transport;
    return Tooltip(
      message:
          'Buscar · Motor H1 144e131 · MASTER máximo sujeto al límite H1.\n'
          'Mezcla digital, sin altavoz ni cola extra.',
      child: Semantics(
        label: 'Posición de escucha',
        child: Slider(
          activeColor: const Color(0xffff7847),
          inactiveColor: Colors.white54,
          max: max(1, t.frames).toDouble(),
          value: (preview ?? t.position.toDouble()).clamp(
            0.0,
            t.frames.toDouble(),
          ),
          semanticFormatterCallback: (v) => _time(v.round()),
          onChanged: widget.enabled ? (v) => setState(() => preview = v) : null,
          onChangeEnd: (v) {
            setState(() => preview = null);
            if (widget.enabled) t.seek(v.round());
          },
        ),
      ),
    );
  }
}

Future<void> _chooseRange(BuildContext context, Transport t) async {
  final length = t.frames.toDouble();
  var range = RangeValues(
    t.position >= length ? 0 : t.position.toDouble(),
    length,
  );
  final choice = await showDialog<RangeValues>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, update) => AlertDialog(
        title: const Text('Repetir escucha'),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '${_time(range.start.round())} – ${_time(range.end.round())}',
              ),
              RangeSlider(
                max: length,
                values: range,
                semanticFormatterCallback: (v) => _time(v.round()),
                onChanged: (v) => update(() => range = v),
              ),
              const Text(
                'Sólo escucha local. No cambia SONG ni la exportación.',
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: range.start.round() < range.end.round()
                ? () => Navigator.pop(context, range)
                : null,
            child: const Text('Repetir'),
          ),
        ],
      ),
    ),
  );
  if (choice != null && context.mounted && length == t.frames) {
    t.repeat((choice.start.round(), choice.end.round()));
  }
}
