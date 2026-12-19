import 'package:material_ui/material_ui.dart';

import 'session.dart';
import 'roll.dart';

const inks = [
  Color(0xff08786a),
  Color(0xff7250ba),
  Color(0xffbc501f),
  Color(0xff3170b2),
  Color(0xff94680a),
];

class Editor extends StatefulWidget {
  const Editor(this.session, this.work, {super.key});
  final Session session;
  final void Function(Future<void> Function()) work;
  @override
  State<Editor> createState() => _EditorState();
}

class _EditorState extends State<Editor> {
  Session get s => widget.session;
  Json get m => s.music;
  List get layers => m['layers'];
  int selected = 0, section = 1, step = 1, slot = 1, pitch = 60, velocity = 100;
  void change(Json op) => widget.work(() => s.revise(op));
  void command(String cmd, List<String> args) =>
      widget.work(() => s.edit(cmd, args));
  void sequence(String key, Object value) =>
      command('sequence', ['--$key', '$value']);
  void mix(String key, Object value) =>
      change({'op': 'mix', 'layer': layers[selected]['id'], key: value});
  Widget heading(String text) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 10),
    child: Text(
      text,
      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
    ),
  );
  Widget strip(List<Widget> children) => Wrap(
    spacing: 12,
    runSpacing: 8,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: children,
  );
  Widget panel(List<Widget> children) => Card(
    color: Colors.white,
    margin: const EdgeInsets.only(bottom: 14),
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    ),
  );
  Widget dial(
    String label,
    int n,
    void Function(int) apply, {
    int min = 0,
    int max = 100,
  }) {
    int current = n;
    return StatefulBuilder(
      key: ValueKey('$label:$n:${s.path}'),
      builder: (_, refresh) => SizedBox(
        width: 220,
        child: Column(
          children: [
            Text('$label   $current'),
            Slider(
              min: min.toDouble(),
              max: max.toDouble(),
              divisions: max - min,
              value: current.clamp(min, max).toDouble(),
              onChanged: (v) => refresh(() => current = v.round()),
              onChangeEnd: (v) {
                refresh(() => current = n);
                if (v.round() != n) apply(v.round());
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget group(String key, List values, List<String> names, List<int> maxima) =>
      strip([
        for (int i = 0; i < 4; i++)
          dial(names[i], values[i], (n) {
            final next = [...values]..[i] = n;
            if (key == 'fx') {
              change({'op': 'effects', 'fx': next});
            } else {
              mix(key, next);
            }
          }, max: maxima[i]),
      ]);
  Widget arrangement() {
    final arr = m['arrangement'], parts = arr['parts'] as List;
    final count = parts.length;
    section = section.clamp(1, count == 0 ? 1 : count);
    final enabled = m['layers_enabled'] == true;
    final solo = layers.any((l) => l['solo']);
    Widget op(String label, String type, bool allowed, [int? to]) =>
        OutlinedButton(
          onPressed: allowed
              ? () => change({'op': type, 'section': section, 'to': ?to})
              : null,
          child: Text(label),
        );
    return panel([
      strip([
        heading('Arreglo'),
        FilterChip(
          label: const Text('SONG'),
          selected: arr['enabled'],
          onSelected: (v) => change({'op': 'song', 'enabled': v}),
        ),
        if (count > 0) ...[
          Text('Parte $section / $count'),
          op('←', 'move', section > 1, section - 1),
          op('→', 'move', section < count, section + 1),
          op('Duplicar', 'duplicate', count < 16),
          op('Quitar', 'remove', count > 1),
        ],
      ]),
      if (!enabled)
        const Text('Capas desactivadas en esta canción.')
      else if (solo)
        const Text('Solo activo: tiene prioridad sobre el arreglo.')
      else
        Text(
          arr['enabled']
              ? 'Pulsa una celda para activar o quitar una capa de esa parte.'
              : 'SONG desactivado: se escucha una vuelta con los silencios de la mezcla.',
        ),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const SizedBox(width: 160),
                for (int j = 1; j <= count; j++)
                  SizedBox(
                    width: 56,
                    child: TextButton(
                      style: TextButton.styleFrom(
                        backgroundColor: j == section ? Colors.black87 : null,
                        foregroundColor: j == section ? Colors.white : null,
                      ),
                      onPressed: () => setState(() => section = j),
                      child: Text('$j'),
                    ),
                  ),
              ],
            ),
            for (int i = 0; i < layers.length; i++)
              Row(
                children: [
                  SizedBox(
                    width: 160,
                    child: TextButton.icon(
                      style: TextButton.styleFrom(
                        alignment: Alignment.centerLeft,
                        foregroundColor: inks[i % inks.length],
                      ),
                      onPressed: () => setState(() => selected = i),
                      icon: Icon(
                        i == selected
                            ? Icons.radio_button_checked
                            : Icons.radio_button_off,
                        size: 16,
                      ),
                      label: Text(
                        layers[i]['instrument'] ?? 'Capa ${layers[i]["id"]}',
                      ),
                    ),
                  ),
                  for (int j = 0; j < count; j++)
                    cell(
                      i,
                      j,
                      parts[j].contains(layers[i]['id']) ||
                          !arr['known_layers'].contains(layers[i]['id']),
                      enabled,
                    ),
                ],
              ),
          ],
        ),
      ),
    ]);
  }

  Widget cell(int i, int j, bool on, bool enabled) {
    final layer = layers[i];
    return SizedBox(
      width: 56,
      height: 40,
      child: Padding(
        padding: const EdgeInsets.all(2),
        child: IconButton(
          tooltip: '${layer["instrument"]} · Parte ${j + 1}',
          isSelected: on,
          style: IconButton.styleFrom(
            backgroundColor: on
                ? inks[i % inks.length]
                : const Color(0xffe6e9e3),
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(6),
            ),
          ),
          onPressed: enabled
              ? () {
                  setState(() {
                    selected = i;
                    section = j + 1;
                  });
                  change({
                    'op': 'toggle',
                    'section': j + 1,
                    'layer': layer['id'],
                  });
                }
              : null,
          icon: Icon(
            on ? Icons.graphic_eq : Icons.remove,
            size: 17,
            color: on ? Colors.white : Colors.black26,
          ),
        ),
      ),
    );
  }

  Widget mixer() {
    final l = layers[selected];
    final palette = s.info['palette'] as List;
    return panel([
      strip([
        heading('Capa ${l["id"]}'),
        DropdownButton<int>(
          value: palette.any((p) => p['part'] == l['part']) ? l['part'] : null,
          items: [
            for (final p in palette)
              DropdownMenuItem<int>(value: p['part'], child: Text(p['name'])),
          ],
          onChanged: (v) => mix('part', v!),
        ),
        FilterChip(
          label: const Text('Solo'),
          selected: l['solo'],
          onSelected: (v) => mix('solo', v),
        ),
        FilterChip(
          label: const Text('Silencio'),
          selected: l['mute'],
          onSelected: m['arrangement']['enabled']
              ? null
              : (v) => mix('mute', v),
        ),
        for (final d in [-12, -1, 1, 12])
          OutlinedButton(
            onPressed: () =>
                command('edit', ['--layer', '${l["id"]}', '--transpose=$d']),
            child: Text(d < 0 ? '$d' : '+$d'),
          ),
        dial('Volumen', 100 - l['attenuation'] as int, (v) => mix('volume', v)),
      ]),
      group(
        'knobs',
        l['knobs'],
        ['K1', 'K2', 'K3', 'K4'],
        [100, 100, 100, 100],
      ),
      ExpansionTile(
        title: const Text('Envolvente y LFO'),
        children: [
          group(
            'adsr',
            l['adsr'],
            ['Ataque', 'Caída', 'Sostenido', 'Liberación'],
            [100, 100, 100, 100],
          ),
          group(
            'lfo',
            l['lfo'],
            ['Forma', 'Frecuencia', 'Profundidad', 'Destino'],
            [5, 100, 100, 6],
          ),
        ],
      ),
    ]);
  }

  Widget selectNumber(
    String name,
    int value,
    List<int> values,
    void Function(int) apply,
  ) => strip([
    Text(name),
    DropdownButton<int>(
      value: value,
      items: [
        for (final v in values) DropdownMenuItem(value: v, child: Text('$v')),
      ],
      onChanged: (v) => apply(v!),
    ),
  ]);
  Widget pattern() {
    final count = s.info['pasos_activos'] as int;
    step = step.clamp(1, count);
    final notes = m['steps'] as List;
    final note = notes
        .where((v) => v['step'] == step - 1 && v['slot'] == slot - 1)
        .firstOrNull;
    final layer = layers.isNotEmpty && m['layers_enabled']
        ? layers[selected]
        : null;
    final args = ['--step', '$step', '--slot', '$slot'];
    return panel([
      strip([
        heading('Secuenciador'),
        for (final mode in ['loop', 'step'])
          ChoiceChip(
            label: Text(mode.toUpperCase()),
            selected: m['mode'] == mode,
            onSelected: (_) => sequence('mode', mode),
          ),
        dial(
          'Tempo',
          m['tempo'],
          (v) => sequence('tempo', v),
          min: 40,
          max: 240,
        ),
        dial('Swing', m['swing'], (v) => sequence('swing', v)),
      ]),
      if (m['mode'] == 'loop' && layer != null)
        Roll(
          layer: layer['id'],
          ticks: m['loop_ticks'],
          ink: inks[selected % inks.length],
          change: change,
          notes: (s.info['loop_notes'] as List)
              .cast<Json>()
              .where((n) => n['layer'] == layer['id'])
              .toList(),
        ),
      if (m['mode'] == 'step') ...[
        strip([
          selectNumber('Compases', m['bars'], [
            1,
            2,
            4,
            8,
            16,
            32,
            64,
            128,
          ], (v) => sequence('bars', v)),
          selectNumber('Rejilla  1 /', [8, 16, 32][m['step_grid']], [
            8,
            16,
            32,
          ], (v) => sequence('grid', v)),
          Text('$count pasos activos'),
        ]),
        Wrap(
          spacing: 4,
          children: [
            for (int j = 1; j <= count; j++)
              ChoiceChip(
                label: Text(
                  '$j${notes.any((n) => n["step"] == j - 1) ? " •" : ""}',
                ),
                selected: j == step,
                onSelected: (_) => setState(() => step = j),
              ),
          ],
        ),
        strip([
          selectNumber('Posición', slot, [
            1,
            2,
            3,
            4,
            5,
            6,
            7,
            8,
          ], (v) => setState(() => slot = v)),
          Text(
            note == null
                ? 'Vacía'
                : 'Nota ${note["note"]} · Vel. ${note["velocity"]} · Capa ${note["layer"]}',
          ),
          dial('Nota MIDI', pitch, (v) => setState(() => pitch = v), max: 127),
          dial(
            'Velocidad',
            velocity,
            (v) => setState(() => velocity = v),
            min: 1,
            max: 127,
          ),
          FilledButton(
            onPressed: () => command('step', [
              ...args,
              '--note',
              '$pitch',
              '--velocity',
              '$velocity',
              '--layer',
              '${layer?["id"] ?? 0}',
            ]),
            child: Text(
              '${note == null ? "Añadir" : "Sustituir"} · ${layer?["instrument"] ?? "Actual"}',
            ),
          ),
          TextButton(
            onPressed: note == null
                ? null
                : () => command('step', [...args, '--clear']),
            child: const Text('Borrar'),
          ),
        ]),
      ],
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final fx = s.info['fx_index'];
    return SingleChildScrollView(
      padding: const EdgeInsets.all(18),
      child: Column(
        children: [
          arrangement(),
          if (layers.isNotEmpty && m['layers_enabled']) mixer(),
          pattern(),
          if (fx != null)
            panel([
              heading('Efectos de la mezcla'),
              group(
                'fx',
                m['instruments'][fx]['fx'],
                ['Eco', 'Tiempo', 'Espacio', 'Tono'],
                [100, 7, 100, 100],
              ),
            ]),
        ],
      ),
    );
  }
}
