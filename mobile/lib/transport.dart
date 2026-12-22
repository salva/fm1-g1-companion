import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

const _rate = 44100;
const _audio = MethodChannel('fm1/audio');
const _graphite = Color(0xff202825);
const _ivory = Color(0xffeff1ed);
const _orange = Color(0xffff7847);

enum _Phase {
  stopped('Detenido'),
  preparing('Preparando…'),
  playing('Reproduciendo'),
  paused('Pausa'),
  finished('Fin');

  const _Phase(this.label);
  final String label;
}

/// One owner per activity. Every explicit play gets a new focus/render/output id.
class Transport extends ChangeNotifier with WidgetsBindingObserver {
  Transport(this._prepare, this._cancelRender) {
    WidgetsBinding.instance.addObserver(this);
    _audio.setMethodCallHandler(_event);
  }

  final Future<File> Function() _prepare;
  final void Function() _cancelRender;
  static int _serial = 0;
  int _id = 0, _frames = 0, _position = 0, _parts = 1;
  String? _revision, _message;
  String _engine = '';
  (int, int)? _interval;
  _Phase _phase = _Phase.stopped;
  bool _rendering = false, _disposed = false;

  bool get active => _phase == _Phase.preparing || _phase == _Phase.playing;
  int get part =>
      _frames == 0 ? 1 : min(_parts, 1 + _position * _parts ~/ _frames);
  double get fraction => _frames == 0 ? 0 : _position / _frames;

  void bind(String revision, Map<String, dynamic> info) {
    if (_revision == revision) return;
    _invalidate();
    _revision = revision;
    final delivery = info['delivery'];
    _frames = delivery?['wav_supported'] == false
        ? 0
        : delivery?['frames'] ?? 0;
    _engine = delivery?['engine'] ?? '';
    _parts = max(1, (info['SONG']?['capas_por_parte'] as List?)?.length ?? 1);
    _interval = null;
    _position = 0;
    _set(_Phase.stopped);
  }

  void _set(_Phase phase, [String? message]) {
    _phase = phase;
    _message = message;
    notifyListeners();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) pause();
  }

  void toggle() {
    if (active) {
      pause();
    } else if (_frames > 0 && !_disposed) {
      unawaited(_play());
    }
  }

  Future<void> _play() async {
    final id = _id = ++_serial;
    final first = _interval?.$1 ?? 0;
    final end = _interval?.$2 ?? _frames;
    if (_position < first || _position >= end) _position = first;
    _set(_Phase.preparing);
    if (_id != id) return;
    try {
      final armed = await _audio.invokeMethod<bool>('arm', {'id': id});
      if (_id != id) return;
      if (armed != true) {
        _set(_Phase.paused, 'Sin foco de audio. Vuelve a pulsar Reproducir.');
        return;
      }
      _rendering = true;
      final file = await _prepare();
      if (_id != id) return;
      _rendering = false;
      final accepted = await _audio.invokeMethod<bool>('play', {
        'id': id,
        'path': file.path,
        'frames': _frames,
        'start': _position,
        'end': end,
        'loop': _interval?.$1 ?? -1,
      });
      if (_id == id && accepted != true) _fail('Salida interrumpida.');
    } catch (_) {
      if (_id != id) return;
      final rendering = _rendering;
      _rendering = false;
      _fail(
        rendering
            ? 'No se pudo preparar la mezcla G1.'
            : 'Salida de audio no disponible.',
      );
    }
  }

  void _fail(String reason) {
    _invalidate();
    _set(
      _Phase.paused,
      '$reason Comprueba el dispositivo y vuelve a intentarlo.',
    );
  }

  Future<void> _event(MethodCall call) async {
    final args = call.arguments as Map;
    if (_disposed || args['id'] != _id || !active) return;
    final frame = args['frame'] as int?;
    if (frame != null) _position = frame.clamp(0, _frames);
    switch (call.method) {
      case 'playing':
      case 'position':
        _set(_Phase.playing);
      case 'finished':
        _position = _frames;
        _set(_Phase.finished);
      case 'interrupted':
        _invalidate();
        _set(
          _Phase.paused,
          'Audio interrumpido. Pulsa Reproducir para continuar.',
        );
      case 'wav':
        _fail('El WAV no coincide con la toma G1.');
      case 'output':
        _fail('Falló la salida de audio.');
    }
  }

  void _invalidate({bool keepPosition = false}) {
    final previous = _id;
    _id = ++_serial;
    if (active) unawaited(_release(previous, _id, keepPosition));
    if (_rendering) {
      _rendering = false;
      _cancelRender();
    }
  }

  Future<void> _release(int previous, int token, bool keepPosition) async {
    try {
      final frame = await _audio.invokeMethod<int>('stop', {'id': previous});
      if (keepPosition && _id == token && frame != null) {
        _position = frame.clamp(0, _frames);
        notifyListeners();
      }
    } on MissingPluginException {
      // No native output was attached.
    } on PlatformException {
      if (!_disposed && _id == token) {
        _set(_Phase.paused, 'Error al cerrar la salida.');
      }
    }
  }

  void pause() {
    if (!active) return;
    _invalidate(keepPosition: true);
    _set(_Phase.paused);
  }

  void stop() {
    _invalidate();
    _position = 0;
    _set(_Phase.stopped);
  }

  void seekPart(int oneBased) {
    if (oneBased < 1 || oneBased > _parts) return;
    _seek(((oneBased - 1) * _frames + _parts - 1) ~/ _parts);
  }

  void _seek(int frame) {
    _invalidate();
    _position = frame.clamp(0, _frames);
    _set(_position == _frames ? _Phase.finished : _Phase.paused);
  }

  @override
  void dispose() {
    _disposed = true;
    _invalidate();
    WidgetsBinding.instance.removeObserver(this);
    _audio.setMethodCallHandler(null);
    super.dispose();
  }
}

String _clock(int frame) {
  final ticks = (frame * 100 / _rate).round();
  String two(int value) => value.toString().padLeft(2, '0');
  return '${two(ticks ~/ 6000)}:${two(ticks ~/ 100 % 60)},${two(ticks % 100)}';
}

class TransportBar extends StatelessWidget {
  const TransportBar(
    this.transport, {
    super.key,
    required this.enabled,
    this.compact = false,
  });

  final Transport transport;
  final bool enabled, compact;

  Future<void> _edit(BuildContext context, bool repeat) async {
    final t = transport;
    t.pause();
    final revision = t._revision;
    final range = await showDialog<(int, int)>(
      context: context,
      builder: (_) => _Times(t, repeat),
    );
    if (!context.mounted ||
        t._disposed ||
        revision != t._revision ||
        range == null) {
      return;
    }
    if (repeat) t._interval = range.$2 == 0 ? null : range;
    t._seek(range.$1);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: transport,
    builder: (context, _) {
      final t = transport;
      final ready = enabled && t._frames > 0;
      final range = t._interval;
      Widget button(
        String label,
        IconData icon,
        VoidCallback action, {
        bool primary = false,
      }) => IconButton(
        tooltip: label,
        style: IconButton.styleFrom(
          minimumSize: const Size.square(48),
          foregroundColor: primary ? _graphite : _ivory,
          backgroundColor: primary ? _orange : null,
          disabledForegroundColor: Colors.white54,
        ),
        onPressed: ready || (t.active && (primary || icon == Icons.stop))
            ? action
            : null,
        icon: Icon(icon),
      );
      final play = button(
        t.active ? 'Pausar' : 'Reproducir',
        t.active ? Icons.pause : Icons.play_arrow,
        t.toggle,
        primary: true,
      );
      final stop = button('Detener', Icons.stop, t.stop);
      final state = Semantics(liveRegion: true, child: Text(t._phase.label));
      return Material(
        color: _graphite,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: DefaultTextStyle(
            style: const TextStyle(
              color: _ivory,
              fontSize: 14,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (compact)
                  Row(
                    children: [
                      Expanded(child: state),
                      play,
                      const SizedBox(width: 8),
                      stop,
                    ],
                  )
                else ...[
                  Wrap(
                    spacing: 12,
                    alignment: WrapAlignment.center,
                    children: [
                      state,
                      Text(
                        'G1 ${t._engine.substring(0, min(t._engine.length, 10))}',
                      ),
                      Text('Parte ${t.part} de ${t._parts}'),
                    ],
                  ),
                  Text('${_clock(t._position)} / ${_clock(t._frames)}'),
                  Semantics(
                    label: 'Posición',
                    child: Slider(
                      activeColor: _orange,
                      inactiveColor: Colors.white54,
                      value: t.fraction,
                      semanticFormatterCallback: (v) =>
                          _clock((v * t._frames).round()),
                      onChanged: ready
                          ? (v) => t._seek((v * t._frames).round())
                          : null,
                    ),
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    alignment: WrapAlignment.center,
                    children: [
                      button('Inicio', Icons.skip_previous, () => t._seek(0)),
                      play,
                      stop,
                      button(
                        'Ir a tiempo',
                        Icons.timer_outlined,
                        () => _edit(context, false),
                      ),
                      button(
                        'Repetir intervalo',
                        range == null ? Icons.repeat : Icons.repeat_on,
                        () => _edit(context, true),
                      ),
                    ],
                  ),
                  if (range != null)
                    Text('Repetir ${_clock(range.$1)} – ${_clock(range.$2)}'),
                ],
                if (t._frames <= 0)
                  const Text('Mezcla WAV G1 no disponible.')
                else if (t._message != null)
                  Semantics(liveRegion: true, child: Text(t._message!)),
              ],
            ),
          ),
        ),
      );
    },
  );
}

class _Times extends StatefulWidget {
  const _Times(this.transport, this.repeat);
  final Transport transport;
  final bool repeat;

  @override
  State<_Times> createState() => _TimesState();
}

class _TimesState extends State<_Times> {
  final form = GlobalKey<FormState>();
  late final t = widget.transport;
  late final repeat = widget.repeat;
  late int start = repeat ? t._interval?.$1 ?? 0 : t._position;
  late int end = t._interval?.$2 ?? t._frames;

  Widget field(bool last) => TextFormField(
    initialValue: ((last ? end : start) / _rate).toStringAsFixed(5),
    decoration: InputDecoration(labelText: last ? 'Fin (s)' : 'Inicio (s)'),
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
    validator: (text) {
      final value = double.tryParse((text ?? '').replaceAll(',', '.'));
      if (value == null ||
          !value.isFinite ||
          value < 0 ||
          value > t._frames / _rate + .00001) {
        return 'Tiempo fuera de la toma';
      }
      final frame = (value * _rate).round();
      if (frame > t._frames) return 'Tiempo fuera de la toma';
      if (last) {
        if (frame <= start) return 'Fin posterior al inicio';
        end = frame;
      } else {
        start = frame;
      }
      return null;
    },
  );

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    insetPadding: const EdgeInsets.all(12),
    title: Text(repeat ? 'Repetir intervalo' : 'Ir a tiempo'),
    content: Form(
      key: form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          field(false),
          if (repeat) field(true),
          if (repeat && t._interval != null)
            TextButton(
              onPressed: () => Navigator.pop(context, (t._position, 0)),
              child: const Text('Quitar repetición'),
            ),
          FilledButton(
            onPressed: () {
              if (form.currentState!.validate()) {
                Navigator.pop(context, (start, end));
              }
            },
            child: const Text('Aplicar'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar'),
          ),
        ],
      ),
    ),
  );
}
