import 'dart:io';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'draft_store.dart';

part 'pattern_draft.dart';
part 'pattern_roll.dart';

typedef _Json = Map<String, dynamic>;

class PatternEditor extends StatefulWidget {
  const PatternEditor({
    super.key,
    required this.info,
    required this.layer,
    required this.revision,
    required this.apply,
    this.drafts,
  });

  final Map<String, dynamic> info;
  final int layer;
  final String revision;
  final Directory? drafts;
  final void Function(Map<String, dynamic> action, String title) apply;

  @override
  State<PatternEditor> createState() => _PatternEditorState();
}

String _pitch(int n) =>
    '${const ['Do', 'Do♯', 'Re', 'Re♯', 'Mi', 'Fa', 'Fa♯', 'Sol', 'Sol♯', 'La', 'La♯', 'Si'][n % 12]}${n ~/ 12 - 1} · $n';

class _PatternEditorState extends State<PatternEditor>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;
  int tab = 0, step = 0, page = 0;
  int? selected;
  bool listOnly = false;
  bool opening = false;
  _Json get info => widget.info;
  _Json get music => info['music'];
  int get layer => widget.layer;
  String get mode => info['modo'];
  int get ticks => music['loop_ticks'];
  int get active => info['pasos_activos'];
  int get grid => const [8, 16, 32][music['step_grid']];
  List<_Json> get steps => (music['steps'] as List).cast<_Json>();
  List<_Json> get notes => (info['loop_notes'] as List)
      .cast<_Json>()
      .where((n) => layer == 0 || n['layer'] == layer)
      .toList();
  Map<int, String> get targets => {
    0: 'Instrumento actual',
    if (music['layers_enabled'] == true)
      for (final l in music['layers'])
        if (l['instrument'] != null)
          l['id']: 'Capa ${l['id']} · ${l['instrument']}',
  };
  bool get canEdit => layer != 0 && targets.containsKey(layer);
  String owner(int id) => targets[id] ?? 'Capa $id no disponible';

  @override
  void didUpdateWidget(PatternEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.revision != widget.revision || oldWidget.layer != layer) {
      selected = null;
      page = 0;
    }
  }

  Future<void> edit(
    String title,
    String scope, {
    Map<String, _Field> fields = const {},
    String confirm = 'Aplicar',
    bool inserting = false,
    Object? source,
    String? Function(_Json)? validate,
    String Function(_Json)? preview,
    required _Json Function(_Json) action,
  }) async {
    if (opening) return;
    final revision = widget.revision, id = layer, directory = widget.drafts;
    final activeMode = mode;
    bool current() =>
        mounted &&
        widget.revision == revision &&
        layer == id &&
        widget.drafts?.path == directory?.path;
    final initial = {for (final e in fields.entries) e.key: e.value.initial};
    final store = DraftStore(
      directory,
      ['pattern', revision, id, activeMode, inserting, action(initial), source],
      {for (final e in initial.entries) e.key: '${e.value}'},
    );
    opening = true;
    final saved = await store.open(context, title, revision);
    opening = false;
    if (!mounted || !current() || saved == null) return;
    final result = await showDialog<_Json>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _Draft(
        store: store,
        saved: saved,
        title: title,
        scope:
            'Revisión $revision · $activeMode activo\n$scope\nTodas sus apariciones en SONG.',
        inserting: inserting,
        fields: fields,
        confirm: confirm,
        validate: validate,
        preview: preview,
        current: current,
      ),
    );
    if (result != null && current()) widget.apply(action(result), title);
  }

  void activateMode(String next) {
    final count = next == 'LOOP'
        ? (info['loop_notes'] as List).length
        : steps.where((n) => n['step'] < active).length;
    edit(
      'Activar $next',
      'Todo el arreglo · $count notas activas en $next. '
          '${count == 0 ? 'El destino está vacío. ' : ''}Se conservan ambos patrones.',
      confirm: 'Activar $next',
      action: (_) => {'op': 'sequence', 'mode': next.toLowerCase()},
    );
  }

  Widget switchMode(String next) => OutlinedButton(
    onPressed: () => activateMode(next),
    child: Text('Activar $next'),
  );

  Widget heading(String text) => Padding(
    padding: const EdgeInsets.only(top: 16, bottom: 8),
    child: Semantics(
      header: true,
      child: Text(text, style: Theme.of(context).textTheme.titleMedium),
    ),
  );

  List<Widget> rhythm() => [
    heading('${info['bpm']} BPM · ${info['compas']} · Swing ${info['swing']}'),
    Text(
      'Arreglo · ${info['duracion_segundos']} s\nLOOP · $ticks ticks · ${info['notas_bucle']} notas\nSTEP · $active pasos · ${steps.length} notas guardadas',
    ),
    const SizedBox(height: 12),
    Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        FilledButton(
          onPressed: () => edit(
            'Tempo y swing',
            'Todo el arreglo. El swing no altera LOOP ni se aplica en 1/32.',
            fields: {
              'bpm': _Field('Tempo (BPM)', info['bpm'], 40, 240),
              'swing': _Field('Swing', info['swing'], 0, 100),
            },
            action: (v) => {'op': 'sequence', ...v},
          ),
          child: const Text('Tempo y swing'),
        ),
        switchMode(mode == 'LOOP' ? 'STEP' : 'LOOP'),
      ],
    ),
    heading('Transponer · $mode'),
    if (!canEdit)
      const Text('Selecciona una capa activa con instrumento.')
    else ...[
      Text(owner(layer)),
      if ((mode == 'STEP' ? steps : notes).any((n) => n['layer'] == layer))
        OutlinedButton(
          onPressed: transpose,
          child: const Text('Transponer capa'),
        )
      else
        TextButton(
          onPressed: () => setState(() => tab = mode == 'STEP' ? 1 : 2),
          child: Text(
            'Sin notas en $mode · Consultar ${mode == 'STEP' ? 'LOOP' : 'STEP'}',
          ),
        ),
    ],
  ];

  void transpose() {
    final pitches = (music[mode == 'STEP' ? 'steps' : 'events'] as List)
        .where((n) => n['layer'] == layer)
        .map<int>((n) => n['note'])
        .toList();
    edit(
      'Transponer capa',
      '${owner(layer)} · Sólo $mode${mode == 'STEP' ? ', incluidos los pasos ocultos' : ''}.',
      fields: {'semitones': const _Field('Semitonos', 0, -127, 127)},
      source: pitches,
      validate: (v) =>
          pitches.any((n) => n + v['semitones'] < 0 || n + v['semitones'] > 127)
          ? 'Alguna altura saldría del rango MIDI 0–127.'
          : null,
      action: (v) => {'op': 'transpose', 'layer': layer, ...v},
    );
  }

  Map<String, _Field> pitchFields(_Json? n) => {
    'note': _Field('Altura MIDI', n?['note'] ?? 60, 0, 127),
    'velocity': _Field('Velocidad', n?['velocity'] ?? 100, 1, 127),
  };

  String description(_Json n) {
    final end = n['release'] == null
        ? 'Liberación desconocida · protegida'
        : '${n['duration']} ticks · Fin ${n['tick'] + n['duration']} (#${n['release']})';
    return '#${n['event']} · ${_pitch(n['note'])} · Vel. ${n['velocity']}\n${owner(n['layer'])} · Inicio ${n['tick']}\n$end';
  }

  void noteEdit(_Json? n, {bool delete = false}) {
    final events = music['events'] as List;
    edit(
      delete
          ? 'Borrar nota'
          : n == null
          ? 'Añadir nota'
          : 'Editar nota',
      'LOOP · ${n == null ? owner(layer) : description(n)}\nFin antes de $ticks ticks.',
      confirm: delete ? 'Borrar' : 'Aplicar',
      inserting: n == null,
      source: [ticks, n?['release']],
      fields: delete
          ? {}
          : {
              'tick': _Field('Inicio', n?['tick'] ?? 0, 0, ticks - 1),
              'duration': _Field(
                'Duración',
                n?['duration'] ?? math.min(24, ticks - 1),
                1,
                ticks - 1,
              ),
              ...pitchFields(n),
            },
      validate: delete
          ? null
          : (v) {
              final int end = v['tick'] + v['duration'];
              if (end >= ticks) return 'El fin debe ser anterior a $ticks.';
              if (n == null && events.length > 2046) {
                return 'Máximo 2048 eventos LOOP.';
              }
              if (notes.any(
                (other) =>
                    other['event'] != n?['event'] &&
                    other['note'] == v['note'] &&
                    other['tick'] < end &&
                    other['release'] != null &&
                    other['tick'] + other['duration'] > v['tick'],
              )) {
                return 'Se solapan notas de la misma altura en esta capa.';
              }
              return null;
            },
      action: (v) => {
        'op': 'revise',
        'changes': [
          {
            'op': delete ? 'delete_note' : 'note',
            'layer': layer,
            if (n != null) 'event': n['event'],
            ...v,
          },
        ],
      },
    );
  }

  List<Widget> loop() {
    final all = notes;
    final note = all.where((n) => n['event'] == selected).firstOrNull;
    return [
      heading('LOOP · ${all.length} ataques · $ticks ticks'),
      const Text(
        '96 ticks por negra · La marca vertical indica un ataque sin fin seguro.',
      ),
      Wrap(
        spacing: 8,
        children: [
          if (mode != 'LOOP')
            switchMode('LOOP')
          else if (!canEdit)
            const Text(
              'Para editar, selecciona una capa activa con instrumento.',
            )
          else if (ticks > 1)
            FilledButton(
              onPressed: () => noteEdit(null),
              child: const Text('Añadir nota'),
            ),
          if (all.isNotEmpty)
            TextButton(
              onPressed: () => setState(() => listOnly = !listOnly),
              child: Text(listOnly ? 'Mostrar regla' : 'Sólo lista'),
            ),
        ],
      ),
      if (all.isNotEmpty && ticks > 0)
        Visibility(
          visible: !listOnly,
          maintainState: true,
          child: _Roll(
            notes: all,
            ticks: ticks,
            selected: note,
            select: (n) => setState(() {
              selected = n['event'];
              page = all.indexOf(n) ~/ 8;
            }),
          ),
        ),
      if (note != null) ...[
        Semantics(liveRegion: true, child: Text(description(note))),
        if (note['release'] != null && canEdit && mode == 'LOOP')
          Wrap(
            spacing: 8,
            children: [
              FilledButton(
                onPressed: () => noteEdit(note),
                child: const Text('Editar nota'),
              ),
              OutlinedButton(
                onPressed: () => noteEdit(note, delete: true),
                child: const Text('Borrar nota'),
              ),
            ],
          ),
      ],
      if (all.isNotEmpty) ...[
        heading('Ataques en orden de evento'),
        if (all.length > 8)
          pager(page, (all.length + 7) ~/ 8, (i) => setState(() => page = i)),
        for (final n in all.skip(page * 8).take(8))
          row(
            description(n),
            () => setState(() => selected = n['event']),
            chosen: n == note,
          ),
      ],
    ];
  }

  Widget row(String label, VoidCallback? tap, {bool chosen = false}) =>
      Semantics(
        selected: chosen,
        button: tap != null,
        child: Material(
          color: chosen
              ? Theme.of(context).colorScheme.secondaryContainer
              : Colors.transparent,
          child: InkWell(
            onTap: tap,
            child: Container(
              alignment: Alignment.centerLeft,
              constraints: const BoxConstraints(minHeight: 48),
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(color: Theme.of(context).dividerColor),
                ),
              ),
              padding: const EdgeInsets.all(8),
              child: Text(chosen ? '✓ $label' : label),
            ),
          ),
        ),
      );

  Widget pager(int index, int total, ValueChanged<int> go) => Wrap(
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      IconButton(
        tooltip: 'Anterior',
        onPressed: index > 0 ? () => go(index - 1) : null,
        icon: const Icon(Icons.chevron_left),
      ),
      Text('Página ${index + 1} de $total'),
      IconButton(
        tooltip: 'Siguiente',
        onPressed: index + 1 < total ? () => go(index + 1) : null,
        icon: const Icon(Icons.chevron_right),
      ),
    ],
  );

  String length(int count, int division) {
    final hidden = steps.where((n) => n['step'] >= count).length;
    final perBar = info['step_options']['bars']['1'] as int;
    final effective = count * grid ~/ (perBar * division);
    return '$effective compases efectivos · $count pasos activos · ${64 - count} ocultos ($hidden notas).'
        '${division == 32 ? ' Swing sin efecto.' : ''}';
  }

  void setup(bool bars) {
    final key = bars ? 'bars' : 'grid';
    final options = info['step_options'][key] as _Json;
    final label = bars ? 'Compases pedidos' : 'Rejilla';
    edit(
      label,
      'STEP · ${info['compas']} · Se conservan las posiciones ocultas. Máximo 64 pasos.',
      source: [grid, music['bars'], info['compas']],
      fields: {
        key: _Field.choice(label, bars ? music['bars'] : grid, {
          for (final k in options.keys) int.parse(k): bars ? k : '1/$k',
        }),
      },
      preview: (v) => length(options['${v[key]}'], bars ? grid : v[key]),
      action: (v) => {'op': 'sequence', ...v},
    );
  }

  void position(int slot, _Json? n, {bool clear = false}) {
    final title = 'Paso ${step + 1} · Posición ${slot + 1}';
    final id = n?['layer'] ?? layer;
    edit(
      title,
      'STEP · ${n == null ? 'Libre' : '${owner(id)} · ${_pitch(n['note'])} · Vel. ${n['velocity']}'}',
      source: n?['part'],
      inserting: n == null,
      confirm: clear
          ? 'Vaciar'
          : n == null
          ? 'Añadir'
          : 'Sustituir',
      fields: clear
          ? {}
          : {'layer': _Field.choice('Destino', id, targets), ...pitchFields(n)},
      action: (v) => {
        'op': 'step',
        'step': step + 1,
        'slot': slot + 1,
        'clear': clear,
        if (clear) ...{
          'layer': 0,
          'note': n!['note'],
          'velocity': n['velocity'],
        } else
          ...v,
      },
    );
  }

  List<Widget> chord() {
    final slots = {for (final n in steps) n['step'] * 8 + n['slot']: n};
    final start = step ~/ 16 * 16;
    int count(int i) => steps.where((n) => n['step'] == i).length;
    final editable = step < active && mode == 'STEP';
    return [
      heading('STEP · 1/$grid · ${music['bars']} compases pedidos'),
      Text(
        '${info['ticks_por_paso']} ticks por paso · ${length(active, grid)}',
      ),
      Wrap(
        spacing: 8,
        children: [
          OutlinedButton(
            onPressed: () => setup(false),
            child: const Text('Rejilla'),
          ),
          OutlinedButton(
            onPressed: () => setup(true),
            child: const Text('Compases'),
          ),
          if (mode != 'STEP') switchMode('STEP'),
        ],
      ),
      pager(step ~/ 16, 4, (i) => setState(() => step = i * 16)),
      LayoutBuilder(
        builder: (context, constraints) {
          final minWidth = math.max(
            52.0,
            MediaQuery.textScalerOf(context).scale(44),
          );
          final columns = [8, 4, 2, 1].firstWhere(
            (c) => constraints.maxWidth >= c * (minWidth + 4),
            orElse: () => 1,
          );
          final cell = (constraints.maxWidth - (columns - 1) * 4) / columns;
          return Wrap(
            spacing: 4,
            runSpacing: 4,
            children: [
              for (int i = start; i < start + 16; i++)
                Semantics(
                  label:
                      'Paso ${i + 1}, ${count(i)} notas, ${i < active ? 'activo' : 'oculto'}',
                  selected: i == step,
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      minimumSize: Size(cell, 48),
                      maximumSize: Size(cell, double.infinity),
                      padding: const EdgeInsets.all(4),
                      backgroundColor: i == step
                          ? Theme.of(context).colorScheme.secondaryContainer
                          : null,
                    ),
                    onPressed: () => setState(() => step = i),
                    child: ExcludeSemantics(
                      child: Text(
                        '${i == step ? '✓ ' : ''}${i + 1}\n${i >= active ? '—' : '${count(i)}/8'}',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
      heading('Paso ${step + 1} · ${count(step)}/8 posiciones compartidas'),
      if (step >= active)
        const Text('Paso oculto. Amplía la longitud para editarlo.')
      else if (mode != 'STEP')
        const Text('Activa STEP para editar el acorde.'),
      if (count(step) == 8)
        const Text('Acorde completo. Sustituye o vacía una posición.'),
      for (int i = 0; i < 8; i++) ...slotRows(i, slots[step * 8 + i], editable),
    ];
  }

  List<Widget> slotRows(int i, _Json? n, bool editable) => [
    row(
      'Posición ${i + 1} · ${n == null ? 'Libre' : '${_pitch(n['note'])} · Vel. ${n['velocity']}\n${owner(n['layer'])}'}',
      editable ? () => position(i, n) : null,
    ),
    if (editable && n != null)
      Align(
        alignment: Alignment.centerRight,
        child: TextButton(
          onPressed: () => position(i, n, clear: true),
          child: Text('Vaciar posición ${i + 1}'),
        ),
      ),
  ];

  @override
  Widget build(BuildContext context) {
    super.build(context);
    const names = ['Ritmo', 'Notas', 'Pasos'];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Patrón · $mode activo',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        Wrap(
          spacing: 8,
          children: [
            for (int i = 0; i < names.length; i++)
              ChoiceChip(
                label: Text(names[i]),
                selected: tab == i,
                onSelected: (_) => setState(() => tab = i),
              ),
          ],
        ),
        ...switch (tab) {
          0 => rhythm(),
          1 => loop(),
          _ => chord(),
        },
      ],
    );
  }
}
