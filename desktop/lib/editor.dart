import 'package:material_ui/material_ui.dart';

import 'session.dart';
import 'roll.dart';
import 'steps.dart';
import 'knob.dart';
import 'transport.dart';
import 'playhead.dart';

const inks = [
  Color(0xff00695c),
  Color(0xff684599),
  Color(0xff9e430d),
  Color(0xff275d9c),
  Color(0xff883458),
];

enum Tool {
  song('Arreglo'),
  loop('Notas · LOOP'),
  step('Pasos · STEP'),
  mix('Mezcla');

  const Tool(this.title);
  final String title;
}

class Editor extends StatefulWidget {
  const Editor(this.session, this.work, {super.key, this.transport});
  final Transport? transport;
  final Session session;
  final void Function(Future<void> Function()) work;
  @override
  State<Editor> createState() => _EditorState();
}

class _EditorState extends State<Editor> {
  Session get s => widget.session;
  Json get m => s.music;
  List<Json> get layers => (m['layers'] as List).cast<Json>();
  Json? get layer =>
      layers.where((l) => l['id'] == selected).firstOrNull ??
      layers.firstOrNull;
  int? selected;
  int section = 1;
  double zoom = 1;
  Tool tool = Tool.song;
  bool showSound = false, events = false;
  bool get solo => s.solos.isNotEmpty;
  bool get song => m['arrangement']['enabled'];
  void change(Json op) => widget.work(() => s.revise(op));
  void command(String cmd, List<String> args) =>
      widget.work(() => s.edit(cmd, args));
  void sequence(String key, Object value) =>
      command('sequence', ['--$key', '$value']);
  void mix(int id, String key, Object value) =>
      change({'op': 'mix', 'layer': id, key: value});
  Color ink(int id) => inks[(id - 1) % inks.length];
  String name(Json l) => '${l["id"]} · ${l["instrument"] ?? "Desconocido"}';
  Widget heading(String text) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Text(
      text,
      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 17),
    ),
  );
  Widget strip(List<Widget> children) => Wrap(
    spacing: 8,
    runSpacing: 4,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: children,
  );
  Widget panel(List<Widget> children) => Card(
    color: Colors.white,
    margin: const EdgeInsets.only(bottom: 10),
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    ),
  );
  Widget slider(
    String label,
    int n,
    ValueChanged<int> apply, {
    int min = 0,
    int max = 100,
    List<String>? labels,
    bool vertical = false,
  }) {
    int current = n;
    return StatefulBuilder(
      builder: (_, refresh) {
        final control = Slider(
          min: min.toDouble(),
          max: max.toDouble(),
          divisions: max - min,
          value: current.clamp(min, max).toDouble(),
          semanticFormatterCallback: (v) =>
              '$label ${labels?[v.round()] ?? v.round()}',
          onChanged: (v) => refresh(() => current = v.round()),
          onChangeEnd: (v) {
            refresh(() => current = n);
            if (v.round() != n) apply(v.round());
          },
        );
        return SizedBox(
          width: vertical ? 130 : 210,
          child: Column(
            children: [
              Text('$label   ${labels?[current] ?? current}'),
              if (vertical)
                SizedBox(
                  height: 180,
                  child: RotatedBox(quarterTurns: 3, child: control),
                )
              else
                control,
            ],
          ),
        );
      },
    );
  }

  Widget controls(
    String key,
    List values,
    List<String> names,
    List<int> maxima,
  ) {
    const options = {
      'Forma': ['SINE', 'TRI', 'RAMP', 'SQR', 'STEP', 'DRIFT'],
      'Destino': ['PITCH', 'K1', 'K2', 'K3', 'K4', 'LEVEL', 'PAN'],
      'Tiempo': ['1/32', '1/16', '1/8T', '1/8', '3/16', '1/4', '3/8', '1/2'],
    };
    return strip([
      for (int i = 0; i < 4; i++)
        slider(
          names[i],
          values[i],
          (n) {
            final next = [...values]..[i] = n;
            if (key == 'fx') {
              change({'op': 'effects', 'fx': next});
            } else {
              mix(layer!['id'], key, next);
            }
          },
          max: maxima[i],
          labels: options[names[i]],
        ),
    ]);
  }

  Widget pickLayer() => DropdownButton<int>(
    value: layer?['id'],
    items: [
      for (final l in layers)
        DropdownMenuItem<int>(value: l['id'], child: Text(name(l))),
    ],
    onChanged: (id) => setState(() => selected = id),
  );

  Widget arrangement() {
    final arr = m['arrangement'], parts = arr['parts'] as List;
    final count = parts.length;
    section = section.clamp(1, count == 0 ? 1 : count);
    final enabled = m['layers_enabled'] == true && song;
    Widget op(String label, String type, bool allowed, [int? to]) =>
        OutlinedButton(
          onPressed: allowed && enabled
              ? () => widget.work(() async {
                  await s.revise({'op': type, 'section': section, 'to': ?to});
                  if (mounted) {
                    setState(
                      () => section =
                          to ?? (type == 'duplicate' ? section + 1 : section),
                    );
                  }
                })
              : null,
          child: Text(label),
        );
    return panel([
      strip([
        FilterChip(
          label: const Text('SONG'),
          selected: song,
          onSelected: (v) => change({'op': 'song', 'enabled': v}),
        ),
        if (count > 0) ...[
          Text('Parte $section / $count'),
          if (song && widget.transport != null)
            IconButton(
              tooltip: 'Escuchar desde esta parte',
              icon: const Icon(Icons.play_circle_outline),
              onPressed: () {
                final t = widget.transport!;
                t.seekPart(section);
                if (!t.active) t.play();
              },
            ),
          op('←', 'move', section > 1, section - 1),
          op('→', 'move', section < count, section + 1),
          op('Duplicar', 'duplicate', count < 16),
          op('Quitar', 'remove', count > 1),
        ],
      ]),
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Text(
          !m['layers_enabled']
              ? 'Capas desactivadas · Instrumento actual'
              : solo
              ? 'Solo activo · Se conserva el arreglo sin aplicarlo.'
              : song
              ? 'Una columna = una vuelta. Pulsa una celda para incluir o quitar una capa.'
              : 'Una vuelta · Activa SONG para editar el arreglo.',
        ),
      ),
      if (layer != null && m['layers_enabled'] && s.info['capas'] != null)
        Text(
          audibility(layer!),
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
      if (layers.isNotEmpty)
        LayoutBuilder(
          builder: (context, box) {
            final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
            final h = 48 * scale, w = 165 * scale;
            final size = count == 0
                ? 48.0
                : ((box.maxWidth - w) / count)
                      .clamp(48 * scale, 96 * scale)
                      .toDouble();
            final names = Column(
              children: [
                SizedBox(
                  width: w,
                  height: h,
                  child: const Align(
                    alignment: Alignment.centerLeft,
                    child: Text('CAPAS'),
                  ),
                ),
                for (final l in layers)
                  SizedBox(
                    width: w,
                    height: h,
                    child: TextButton.icon(
                      style: TextButton.styleFrom(
                        alignment: Alignment.centerLeft,
                        foregroundColor: ink(l['id']),
                      ),
                      onPressed: () => setState(() => selected = l['id']),
                      icon: Icon(
                        layer == l
                            ? Icons.radio_button_checked
                            : Icons.radio_button_off,
                        size: 16,
                      ),
                      label: Text(name(l), overflow: TextOverflow.ellipsis),
                    ),
                  ),
              ],
            );
            final matrix = SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: CustomPaint(
                foregroundPainter: song && widget.transport != null
                    ? Playhead(widget.transport!)
                    : null,
                child: Column(
                  children: [
                    Row(
                      children: [
                        for (int j = 1; j <= count; j++)
                          SizedBox(
                            width: size,
                            height: h,
                            child: TextButton(
                              style: TextButton.styleFrom(
                                padding: EdgeInsets.zero,
                                backgroundColor: j == section
                                    ? Colors.black87
                                    : null,
                                foregroundColor: j == section
                                    ? Colors.white
                                    : null,
                              ),
                              onPressed: () => setState(() => section = j),
                              child: Text('$j'),
                            ),
                          ),
                      ],
                    ),
                    for (final l in layers)
                      Row(
                        children: [
                          for (int j = 0; j < count; j++)
                            SizedBox(
                              width: size,
                              height: h,
                              child: cell(
                                l,
                                j,
                                parts[j].contains(l['id']) ||
                                    !arr['known_layers'].contains(l['id']),
                                enabled,
                              ),
                            ),
                        ],
                      ),
                  ],
                ),
              ),
            );
            if (box.maxWidth < w + size * 2) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  pickLayer(),
                  for (int j = 0; j < count; j++)
                    Row(
                      children: [
                        ChoiceChip(
                          label: Text('Parte ${j + 1}'),
                          selected: section == j + 1,
                          onSelected: (_) => setState(() => section = j + 1),
                        ),
                        cell(
                          layer!,
                          j,
                          parts[j].contains(layer!['id']) ||
                              !arr['known_layers'].contains(layer!['id']),
                          enabled,
                        ),
                      ],
                    ),
                ],
              );
            }
            return Row(
              children: [
                names,
                Expanded(child: matrix),
              ],
            );
          },
        ),
      if ((m[m['mode'] == 'loop' ? 'events' : 'steps'] as List? ?? []).any(
        (e) => e['layer'] == 0,
      ))
        const Text(
          'Sin capa · Estas notas no se filtran por parte ni por Solo.',
        ),
    ]);
  }

  String audibility(Json channel) {
    final id = channel['id'];
    final row = (s.info['capas'] as List).firstWhere((c) => c['capa'] == id);
    if (!s.effectiveLayer(id)) {
      return '${name(channel)} · H1 omite esta capa al cargar. Su Solo no se aplica.';
    }
    final parts = s.info['SONG']['capas_por_parte'] as List;
    final pass = song ? section : 1;
    final reasons = [
      if (row['notas'] == 0) 'sin notas activas',
      if (channel['attenuation'] == 100) 'volumen cero',
      if (pass <= parts.length && !parts[pass - 1].contains(id))
        solo
            ? 'otra capa en Solo'
            : song
            ? 'excluida de la parte $pass'
            : 'Silencio',
    ];
    return '${name(channel)} · ${reasons.isEmpty ? "${row["notas"]} ataques · habilitada en vuelta $pass" : reasons.join(" · ")}';
  }

  Widget cell(Json l, int j, bool on, bool enabled) {
    final id = l['id'] as int;
    final title = 'Capa $id · Parte ${j + 1} · ${on ? "Incluida" : "Excluida"}';
    return Padding(
      padding: const EdgeInsets.all(2),
      child: IconButton(
        tooltip: title,
        isSelected: on,
        style: IconButton.styleFrom(
          backgroundColor: on
              ? ink(id).withValues(alpha: 0.16)
              : const Color(0xffedf0ee),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
        ),
        onPressed: enabled
            ? () => change({'op': 'toggle', 'section': j + 1, 'layer': id})
            : null,
        icon: on
            ? CustomPaint(
                size: const Size(54, 24),
                painter: Trace(s.info, id, ink(id)),
              )
            : const Icon(Icons.remove, size: 16, color: Colors.black45),
      ),
    );
  }

  Widget channel(Json l, {bool vertical = false}) {
    final id = l['id'] as int;
    return Column(
      children: [
        strip([
          FilterChip(
            label: const Text('Solo'),
            selected: l['solo'],
            onSelected: (v) => mix(id, 'solo', v),
          ),
          FilterChip(
            label: const Text('Silencio'),
            selected: l['mute'],
            onSelected: song || solo ? null : (v) => mix(id, 'mute', v),
          ),
        ]),
        if (!s.effectiveLayer(id))
          const Text('Sin eventos · H1 no aplica Solo ni Silencio')
        else if (song || solo)
          Text(
            'Silencio sin efecto · ${solo ? "Solo" : "SONG"}',
            style: const TextStyle(fontSize: 12),
          ),
        slider(
          'Volumen',
          100 - l['attenuation'] as int,
          (v) => mix(id, 'volume', v),
          vertical: vertical,
        ),
      ],
    );
  }

  Widget inspector(Json l) {
    final id = l['id'] as int;
    final palette = s.info['palette'] as List;
    final step = m['mode'] == 'step';
    final notes = (m[step ? 'steps' : 'events'] as List).where(
      (e) => e['layer'] == id && (step || e['on']),
    );
    final hidden = step
        ? notes.where((e) => e['step'] >= s.info['pasos_activos']).length
        : 0;
    return panel([
      heading('Capa $id · Sonido'),
      DropdownButton<int>(
        hint: Text('Código ${l["part"]} · desconocido'),
        isExpanded: true,
        value: palette.any((p) => p['part'] == l['part']) ? l['part'] : null,
        items: [
          for (final p in palette)
            DropdownMenuItem<int>(value: p['part'], child: Text(p['name'])),
        ],
        onChanged: (v) => mix(id, 'part', v!),
      ),
      const Text('Timbre compartido por LOOP y STEP'),
      const SizedBox(height: 8),
      strip([
        for (int i = 0; i < 4; i++)
          Knob('K${i + 1}', l['knobs'][i], (v) {
            final next = [...l['knobs']]..[i] = v;
            mix(id, 'knobs', next);
          }, key: ValueKey((id, i, s.path))),
      ]),
      if (tool != Tool.mix) channel(l),
      heading('Transponer · ${s.info["modo"] ?? m["mode"]}'),
      Text(
        notes.isEmpty
            ? 'Sin notas en este patrón'
            : '${notes.length} notas${step ? " · incluye $hidden ocultas" : ""}',
      ),
      strip([
        for (final d in [-12, -1, 1, 12])
          OutlinedButton(
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(56, 36),
              padding: const EdgeInsets.symmetric(horizontal: 10),
            ),
            onPressed: notes.isEmpty
                ? null
                : () => command('edit', ['--layer', '$id', '--transpose=$d']),
            child: Text(d < 0 ? '$d' : '+$d'),
          ),
      ]),
      const Divider(),
      ExpansionTile(
        title: const Text('ENV · Envolvente'),
        children: [
          Semantics(
            label: 'Esquema de la envolvente, sin escala temporal',
            child: CustomPaint(
              size: const Size(236, 76),
              painter: Envelope(l['adsr'], ink(id)),
            ),
          ),
          controls(
            'adsr',
            l['adsr'],
            ['Ataque', 'Caída', 'Sostenido', 'Liberación'],
            [100, 100, 100, 100],
          ),
        ],
      ),
      ExpansionTile(
        title: const Text('LFO · Modulación'),
        children: [
          controls(
            'lfo',
            l['lfo'],
            ['Forma', 'Frecuencia', 'Profundidad', 'Destino'],
            [5, 100, 100, 6],
          ),
        ],
      ),
    ]);
  }

  Widget mixer() {
    final fx = s.info['fx_index'];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (m['layers_enabled'])
          LayoutBuilder(
            builder: (context, box) {
              final stripWidth =
                  (box.maxWidth / (layers.isEmpty ? 1 : layers.length))
                      .clamp(182.0, 230.0)
                      .toDouble();
              return SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final l in layers)
                      SizedBox(
                        width: stripWidth,
                        child: panel([
                          ChoiceChip(
                            label: Text(name(l)),
                            selected: l == layer,
                            onSelected: (_) =>
                                setState(() => selected = l['id']),
                          ),
                          channel(l, vertical: true),
                        ]),
                      ),
                  ],
                ),
              );
            },
          )
        else
          const Text('Capas desactivadas'),
        panel([
          heading('FX · Mezcla completa'),
          if (fx != null) Text('Banco ${fx + 1} · Tono neutro: 50'),
          if (fx == null)
            const Text('Banco no disponible')
          else
            controls(
              'fx',
              m['instruments'][fx]['fx'],
              ['Eco', 'Tiempo', 'Espacio', 'Tono'],
              [100, 7, 100, 100],
            ),
        ]),
      ],
    );
  }

  Future<void> activatePattern(String mode) async {
    final empty = mode == 'step'
        ? s.info['notas_STEP'] == 0
        : s.info['notas_bucle'] == 0;
    if (empty &&
        await showDialog<bool>(
              context: context,
              builder: (ctx) => AlertDialog(
                title: Text('${mode.toUpperCase()} no tiene notas activas'),
                content: const Text(
                  'La reproducción quedará en silencio. El otro patrón se conserva.',
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(ctx, false),
                    child: const Text('Cancelar'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(ctx, true),
                    child: const Text('Activar'),
                  ),
                ],
              ),
            ) !=
            true) {
      return;
    }
    if (mounted) sequence('mode', mode);
  }

  Future<void> resizePattern(String key, int value) async {
    final int count = s.info['step_options'][key]['$value'];
    final current = s.info['pasos_activos'];
    final hidden = (m['steps'] as List)
        .where((n) => n['step'] >= count && n['step'] < current)
        .length;
    if (count < current) {
      final accept = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Acortar STEP de $current a $count pasos'),
          content: Text(
            'Se ocultarán $hidden notas. Se conservan en el proyecto y volverán al ampliar el patrón.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Acortar'),
            ),
          ],
        ),
      );
      if (!mounted || accept != true) return;
    }
    sequence(key, value);
  }

  Widget pattern() {
    final mode = tool == Tool.loop ? 'loop' : 'step';
    final active = m['mode'] == mode;
    final int owner = m['layers_enabled'] ? (layer?['id'] ?? 0) : 0;
    final count = s.info['pasos_activos'] as int;
    Widget select(String key, String label, int value, List<int> items) =>
        strip([
          Text(label),
          DropdownButton<int>(
            value: value,
            items: [
              for (final v in items)
                DropdownMenuItem(value: v, child: Text('$v')),
            ],
            onChanged: active && s.info['step_options'] != null
                ? (v) => resizePattern(key, v!)
                : null,
          ),
        ]);
    return panel([
      if (!active)
        strip([
          const Text('Sólo consulta'),
          FilledButton(
            onPressed: () => activatePattern(mode),
            child: Text('Activar ${mode.toUpperCase()} para editar'),
          ),
        ])
      else
        const Text('Las ediciones afectan a todas las vueltas del patrón.'),
      const SizedBox(height: 8),
      if (tool == Tool.loop) ...[
        strip([
          FilterChip(
            label: const Text('Lista de eventos'),
            selected: events,
            onSelected: (v) => setState(() => events = v),
          ),
          if (!events && owner != 0)
            for (final z in [0.0, 1.0, 2.0, 4.0, 8.0])
              ChoiceChip(
                label: Text(z == 0 ? 'Ajustar' : '${z.toInt()}×'),
                selected: zoom == z,
                onSelected: (_) => setState(() => zoom = z),
              ),
        ]),
        if (events || owner == 0)
          eventList(owner, active)
        else
          Roll(
            zoom: zoom,
            transport: active ? widget.transport : null,
            layer: owner,
            meter: (m['meter'] as List).cast<int>(),
            ticks: m['loop_ticks'],
            ink: ink(owner),
            change: change,
            editable: active,
            notes: (s.info['loop_notes'] as List)
                .cast<Json>()
                .where((n) => n['layer'] == owner)
                .toList(),
          ),
      ] else ...[
        strip([
          select('bars', 'Compases', m['bars'], [1, 2, 4, 8, 16, 32, 64, 128]),
          select('grid', 'Rejilla 1 /', [8, 16, 32][m['step_grid']], [
            8,
            16,
            32,
          ]),
        ]),
        if (m['step_grid'] == 2) const Text('A 1/32 el swing no tiene efecto.'),
        if (s.info['compases_efectivos'] != null)
          Text(
            '${s.info["compases_efectivos"]} compases efectivos · máximo 64 pasos',
          ),
        StepGrid(
          key: ObjectKey(s),
          music: m,
          count: count,
          layer: owner,
          submit: (args) => command('step', args),
        ),
      ],
    ]);
  }

  Widget eventList(int owner, bool active) {
    final roll = Roll(
      layer: owner,
      meter: (m['meter'] as List).cast<int>(),
      ticks: m['loop_ticks'],
      zoom: zoom,
      ink: ink(owner),
      notes: const [],
      change: change,
    );
    final attacks = <int, Json>{
      for (final n in s.info['loop_notes']) n['event'] as int: n,
    };
    final entries = (m['events'] as List).indexed.toList()
      ..sort((a, b) {
        final t = (a.$2['tick'] as int).compareTo(b.$2['tick']);
        return t != 0 ? t : a.$1.compareTo(b.$1);
      });
    return SizedBox(
      height: 320,
      child: ListView.builder(
        primary: false,
        itemCount: entries.length,
        itemBuilder: (context, i) {
          final (index, e) = entries[i];
          final n = attacks[index + 1];
          final edit =
              active &&
              owner != 0 &&
              e['layer'] == owner &&
              n?['release'] != null;
          return ListTile(
            title: Text(
              '${e["tick"]} · ${e["on"] ? "ON" : "OFF"} · ${pitchName(e["note"])} · Vel. ${e["velocity"]} · Capa ${e["layer"]}',
            ),
            trailing: edit ? const Icon(Icons.edit) : null,
            onTap: edit
                ? () => roll.edit(context, e['tick'], e['note'], n)
                : null,
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (ctx, box) {
      final wide =
          box.maxWidth >= 1200 && MediaQuery.textScalerOf(ctx).scale(14) <= 18;
      final sound = layer != null && m['layers_enabled'] == true;
      return Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: box.maxHeight * .38),
                    child: SingleChildScrollView(
                      primary: false,
                      child: strip([
                        for (final t in Tool.values)
                          ChoiceChip(
                            showCheckmark: false,
                            label: Text(t.title),
                            selected: tool == t,
                            onSelected: (_) => setState(() => tool = t),
                          ),
                        if (sound) pickLayer(),
                        if (sound && !wide)
                          FilterChip(
                            label: const Text('Sonido'),
                            selected: showSound,
                            onSelected: (v) => setState(() => showSound = v),
                          ),
                      ]),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: SingleChildScrollView(
                      key: PageStorageKey((s, tool)),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (sound && !wide && showSound) inspector(layer!),
                          switch (tool) {
                            Tool.song => arrangement(),
                            Tool.mix => mixer(),
                            _ => pattern(),
                          },
                          if (tool != Tool.mix)
                            panel([
                              strip([
                                slider(
                                  'Tempo',
                                  m['tempo'],
                                  (v) => sequence('tempo', v),
                                  min: 40,
                                  max: 240,
                                ),
                                slider(
                                  'Swing',
                                  m['swing'],
                                  (v) => sequence('swing', v),
                                ),
                                Text(
                                  m['mode'] == 'loop'
                                      ? 'El swing no recoloca notas LOOP.'
                                      : 'STEP · ${s.info["pasos_activos"]} pasos activos',
                                ),
                              ]),
                            ]),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (sound && wide) ...[
              const SizedBox(width: 12),
              SizedBox(
                width: 310,
                child: SingleChildScrollView(child: inspector(layer!)),
              ),
            ],
          ],
        ),
      );
    },
  );
}

class Envelope extends CustomPainter {
  Envelope(this.values, this.color);
  final List values;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final a = (values[0] as int) + 1,
        d = (values[1] as int) + 1,
        r = (values[3] as int) + 1;
    final scale = (size.width - 8) / (a + d + r + 60);
    final base = size.height - 4;
    final sustain = base - (base - 4) * (values[2] as int) / 100;
    final path = Path()
      ..moveTo(4, base)
      ..lineTo(4 + a * scale, 4)
      ..lineTo(4 + (a + d) * scale, sustain)
      ..lineTo(4 + (a + d + 60) * scale, sustain)
      ..lineTo(size.width - 4, base);
    canvas.drawPath(path, Paint()..color = color.withValues(alpha: .12));
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(Envelope old) =>
      old.values != values || old.color != color;
}

/// Render attacks from the active pattern, not a fictional independent clip.
class Trace extends CustomPainter {
  Trace(this.info, this.id, this.color);
  final Json info;
  final int id;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final m = info['music'], step = m['mode'] == 'step';
    final span = (step ? info['pasos_activos'] : m['loop_ticks']) as int;
    final notes = ((step ? m['steps'] : info['loop_notes']) as List).where(
      (n) => n['layer'] == id && (!step || n['step'] < span),
    );
    final pen = Paint()
      ..color = color
      ..strokeWidth = 2;
    if (notes.isEmpty) {
      canvas.drawLine(
        Offset(size.width / 2 - 5, 11),
        Offset(size.width / 2, 16),
        pen,
      );
      canvas.drawLine(
        Offset(size.width / 2, 16),
        Offset(size.width / 2 + 7, 7),
        pen,
      );
      return;
    }
    final pitches = notes.map<int>((n) => n['note']);
    final lo = pitches.reduce((a, b) => a < b ? a : b),
        hi = pitches.reduce((a, b) => a > b ? a : b);
    for (final n in notes) {
      final x = size.width * (n[step ? 'step' : 'tick'] as int) / span;
      final y = hi == lo
          ? size.height / 2
          : 2 + (size.height - 4) * (hi - (n['note'] as int)) / (hi - lo);
      final w =
          size.width *
          (step ? 0.85 : (n['release'] == null ? 0 : n['duration'] as int)) /
          span;
      canvas.drawLine(
        Offset(x, y),
        Offset(x + w.clamp(2.0, size.width), y),
        pen,
      );
    }
  }

  @override
  bool shouldRepaint(Trace old) =>
      old.info != info || old.id != id || old.color != color;
}
