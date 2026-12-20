import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'session.dart';
import 'transport.dart';
import 'playhead.dart';

String pitchName(int note) {
  const names = [
    'Do',
    'Do♯',
    'Re',
    'Re♯',
    'Mi',
    'Fa',
    'Fa♯',
    'Sol',
    'Sol♯',
    'La',
    'La♯',
    'Si',
  ];
  return '${names[note % 12]}${note ~/ 12 - 1}';
}

class Roll extends StatelessWidget {
  const Roll({
    required this.layer,
    required this.meter,
    required this.zoom,
    this.transport,
    required this.ticks,
    required this.notes,
    required this.ink,
    required this.change,
    this.editable = true,
    super.key,
  });
  final int layer, ticks;
  final List<int> meter;
  final double zoom;
  final Transport? transport;
  final List<Json> notes;
  final Color ink;
  final ValueChanged<Json> change;
  final bool editable;

  Future<void> edit(
    BuildContext context,
    int tick,
    int pitch, [
    Json? existing,
  ]) async {
    final form = GlobalKey<FormState>();
    final values = <String, int>{
      'note': pitch,
      'tick': tick,
      'duration': existing?['duration'] ?? math.min(24, ticks - tick - 1),
      'velocity': existing?['velocity'] ?? 100,
    };
    final event = existing?['event'];
    final result = await showDialog<Json>(
      context: context,
      builder: (ctx) {
        Widget field(String key, String label, int min, int max) =>
            TextFormField(
              decoration: InputDecoration(labelText: label),
              initialValue: '${values[key]}',
              keyboardType: TextInputType.number,
              onChanged: (v) => values[key] = int.tryParse(v) ?? -1,
              validator: (_) {
                if (values[key]! < min || values[key]! > max) {
                  return 'Usa $min–$max';
                }
                if (key == 'duration' &&
                    values['tick']! + values[key]! >= ticks) {
                  return 'La nota debe terminar antes del tick $ticks';
                }
                return null;
              },
            );
        return AlertDialog(
          title: Text(
            '${existing == null ? "Añadir" : "Editar"} nota · Capa $layer',
          ),
          content: SingleChildScrollView(
            child: Form(
              key: form,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  field('note', 'Nota MIDI', 0, 127),
                  field('tick', 'Inicio (ticks)', 0, ticks - 2),
                  field('duration', 'Duración (ticks)', 1, ticks - 1),
                  field('velocity', 'Velocidad', 1, 127),
                ],
              ),
            ),
          ),
          actions: [
            if (existing != null)
              TextButton(
                onPressed: () => Navigator.pop(ctx, <String, dynamic>{
                  'op': 'delete_note',
                  'layer': layer,
                  'event': event,
                }),
                child: const Text('Borrar'),
              ),
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () {
                if (form.currentState!.validate()) {
                  Navigator.pop(ctx, <String, dynamic>{
                    'op': 'note',
                    'layer': layer,
                    'event': ?event,
                    ...values,
                  });
                }
              },
              child: const Text('Aplicar'),
            ),
          ],
        );
      },
    );
    if (result != null && context.mounted) change(result);
  }

  @override
  Widget build(BuildContext context) {
    final pitches = notes.map((n) => n['note'] as int).toSet();
    if (pitches.isEmpty) pitches.add(60);
    final high = math.min(127, pitches.reduce(math.max) + 2);
    final low = math.max(0, pitches.reduce(math.min) - 2);
    final locked = notes.where((n) => n['release'] == null).length;
    final row = math.max(24.0, MediaQuery.textScalerOf(context).scale(16) + 8);
    final beat = 384 ~/ meter[1];
    final bar = beat * meter[0];
    final pianoHeight = row * (high - low + 1);
    final velocities = <int, List<Json>>{};
    for (final n in notes) {
      (velocities[n['tick']] ??= []).add(n);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 16,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('Capa $layer · ${notes.length} notas · $ticks ticks'),
            OutlinedButton.icon(
              onPressed: editable ? () => edit(context, 0, 60) : null,
              icon: const Icon(Icons.add),
              label: const Text('Añadir nota'),
            ),
          ],
        ),
        if (editable)
          const Text(
            'Pulsa una nota para editarla o una celda para añadirla. Cada división son 24 ticks.',
          ),
        if (locked > 0)
          Text(
            '$locked ataques en naranja sin final inequívoco · solo lectura',
          ),
        const SizedBox(height: 8),
        LayoutBuilder(
          builder: (ctx, box) {
            final width = zoom == 0
                ? math.max(1.0, box.maxWidth - 64)
                : math.max(box.maxWidth - 64, ticks * 0.9) * zoom;
            final unit = width / ticks;
            return SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SizedBox(
                width: width + 64,
                height: row + pianoHeight + 78,
                child: CustomPaint(
                  foregroundPainter: transport == null
                      ? null
                      : Playhead(transport!, pattern: true, offset: 64),
                  child: Stack(
                    children: [
                      const Positioned(left: 0, top: 0, child: Text('Compás')),
                      for (int t = 0; t < ticks; t += beat)
                        if (t % bar == 0 || unit * beat >= 42)
                          Positioned(
                            left: 66 + unit * t,
                            top: 0,
                            child: Text(
                              '${t ~/ bar + 1}.${(t % bar) ~/ beat + 1}',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: t % bar == 0
                                    ? FontWeight.bold
                                    : FontWeight.normal,
                              ),
                            ),
                          ),
                      const Positioned(
                        left: 0,
                        bottom: 22,
                        child: Text(
                          'Vel.',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                      const Positioned(
                        left: 64,
                        right: 0,
                        bottom: 0,
                        height: 72,
                        child: ColoredBox(color: Color(0xffedf1ed)),
                      ),
                      for (int p = low; p <= high; p++)
                        Positioned(
                          top: row * (high - p + 1),
                          left: 0,
                          right: 0,
                          height: row - 1,
                          child: Row(
                            children: [
                              SizedBox(
                                width: 64,
                                child: Text(
                                  pitchName(p),
                                  style: const TextStyle(fontSize: 12),
                                ),
                              ),
                              Expanded(
                                child: GestureDetector(
                                  onTapUp: (d) {
                                    final tick =
                                        (d.localPosition.dx / unit / 24)
                                            .floor() *
                                        24;
                                    if (editable && tick < ticks - 1) {
                                      edit(context, tick, p);
                                    }
                                  },
                                  child: ColoredBox(
                                    color: pitchName(p).contains('♯')
                                        ? const Color(0xffe6e9e5)
                                        : const Color(0xfff3f5f2),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      for (int t = 0; t < ticks; t += 24)
                        Positioned(
                          left: 64 + t * unit,
                          top: row,
                          bottom: 0,
                          child: IgnorePointer(
                            child: Container(
                              width: t % bar == 0 ? 2 : 1,
                              color: t % beat == 0
                                  ? Colors.black26
                                  : Colors.black12,
                            ),
                          ),
                        ),
                      for (final n in notes)
                        Positioned(
                          top: row * (high - (n['note'] as int) + 1) + 2,
                          left: 64 + unit * (n['tick'] as int),
                          width: math.max(
                            5.0,
                            n['release'] == null
                                ? 5.0
                                : unit * ((n['duration'] ?? 1) as int) - 1,
                          ),
                          height: row - 5,
                          child: Tooltip(
                            message:
                                '${pitchName(n["note"])} · tick ${n["tick"]} · ${n["release"] == null ? "Final ambiguo" : "${n["duration"]} ticks · vel. ${n["velocity"]}"}',
                            child: Material(
                              color: n['release'] == null
                                  ? Colors.deepOrange
                                  : ink,
                              borderRadius: BorderRadius.circular(4),
                              child: InkWell(
                                onTap: !editable || n['release'] == null
                                    ? null
                                    : () => edit(
                                        context,
                                        n['tick'],
                                        n['note'],
                                        n,
                                      ),
                              ),
                            ),
                          ),
                        ),
                      for (final entry in velocities.entries)
                        Positioned(
                          left: 64 + unit * entry.key,
                          bottom: 0,
                          width: math.min(18, unit * (ticks - entry.key)),
                          height: 72,
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              for (final n in entry.value)
                                Expanded(
                                  child: Tooltip(
                                    message:
                                        '${pitchName(n["note"])} · velocidad ${n["velocity"]} · tick ${entry.key}',
                                    child: Material(
                                      color: Colors.transparent,
                                      child: InkWell(
                                        onTap: editable && n['release'] != null
                                            ? () => edit(
                                                context,
                                                entry.key,
                                                n['note'],
                                                n,
                                              )
                                            : null,
                                        child: Align(
                                          alignment: Alignment.bottomLeft,
                                          child: Container(
                                            width: 6,
                                            height: math.max(
                                              2.0,
                                              70.0 *
                                                  (n['velocity'] as int) /
                                                  127,
                                            ),
                                            color: n['release'] == null
                                                ? Colors.deepOrange
                                                : ink,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}
