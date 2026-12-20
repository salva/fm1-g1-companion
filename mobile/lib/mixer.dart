import 'dart:io';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'draft_store.dart';

part 'mixer_controls.dart';
part 'mixer_diagnosis.dart';

typedef _Json = Map<String, dynamic>;

String _id(int n) => n.toString().padLeft(2, '0');

class Mixer extends StatelessWidget {
  const Mixer({
    super.key,
    required this.info,
    required this.layer,
    required this.section,
    required this.revision,
    required this.apply,
    this.output,
    this.drafts,
  });

  final Map<String, dynamic> info;
  final int layer, section;
  final String revision;
  final void Function(Map<String, dynamic> action, String title) apply;
  final String? output;
  final Directory? drafts;

  @override
  Widget build(BuildContext context) => _Channel(
    key: ValueKey((revision, layer, section, drafts?.path)),
    mixer: this,
  );
}

class _Channel extends StatefulWidget {
  const _Channel({super.key, required this.mixer});
  final Mixer mixer;

  @override
  State<_Channel> createState() => _ChannelState();
}

class _ChannelState extends State<_Channel> {
  Mixer get mixer => widget.mixer;
  int get id => mixer.layer;
  _Json get music => mixer.info['music'];
  bool get enabled => music['layers_enabled'];
  final _current = ValueNotifier(true);
  final _pointers = <int>{};
  bool _multiTouch = false;
  bool _editing = false;

  @override
  void dispose() {
    // The modal route may outlive this particular revision and selection.
    final current = _current;
    WidgetsBinding.instance.addPostFrameCallback((_) => current.value = false);
    super.dispose();
  }

  Future<void> _edit(
    String field,
    String name,
    int value, {
    int? initial,
    List<int>? group,
    int? index,
    List<String>? options,
    bool flag = false,
  }) async {
    if (_multiTouch || _editing) return;
    _editing = true;
    final fx = field == 'fx';
    final scope = fx
        ? 'Mezcla · Banco ${mixer.info['fx_index'] + 1}'
        : 'Capa ${_id(id)}';
    final title = '$scope · $name';
    final store = DraftStore(
      mixer.drafts,
      [
        'mixer',
        mixer.revision,
        mixer.info['modo'],
        id,
        mixer.section,
        field,
        index,
        if (fx) mixer.info['fx_index'],
        group,
      ],
      {'value': '$value'},
    );
    final proposedEdit = initial != null && initial != value;
    final saved = await store.open(
      context,
      title,
      mixer.revision,
      proposedEdit: proposedEdit,
    );
    if (!mounted || saved == null) {
      _editing = false;
      return;
    }
    final proposed = saved['value'] ?? '${initial ?? value}';
    if (saved.isEmpty && proposedEdit) {
      store.update({'value': proposed});
    }
    final draft = _Draft(
      store: store,
      title: title,
      base:
          '${mixer.revision} · ${mixer.info['modo']} · parte ${_id(mixer.section)}',
      scope: fx
          ? 'Todas las capas y vueltas'
          : 'LOOP y STEP · todas las vueltas${field == 'part' ? ' · conserva mandos' : ''}',
      current: _current,
      original: value,
      initial: proposed,
      palette: field == 'part'
          ? (mixer.info['palette'] as List).cast<_Json>()
          : null,
      options: options,
      flag: flag,
      envelope: field == 'adsr' ? group : null,
      index: index,
    );
    final choice = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      isDismissible: false,
      enableDrag: false,
      builder: (_) => draft,
    );
    _editing = false;
    if (!mounted || choice == null || choice == value) return;
    final Object next = group != null
        ? (List.of(group)..[index!] = choice)
        : flag
        ? choice == 1
        : choice;
    final label = switch (field) {
      'part' => draft.palette!.firstWhere((p) => p['part'] == choice)['name'],
      'solo' || 'mute' => choice == 1 ? 'Sí' : 'No',
      _ => options?[choice] ?? choice,
    };
    mixer.apply({
      'op': 'revise',
      'changes': [
        if (fx)
          {'op': 'effects', 'fx': next}
        else
          {'op': 'mix', 'layer': id, field: next},
      ],
    }, '$title · $label');
  }

  Widget _panel(String title, List<Widget> children) => Card(
    margin: const EdgeInsets.only(bottom: 12),
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleLarge),
          ...children,
        ],
      ),
    ),
  );

  Widget _group(String field, List raw, List<String> names) {
    const labels = {
      'Forma': ['SINE', 'TRI', 'RAMP', 'SQR', 'STEP', 'DRIFT'],
      'Destino': ['PITCH', 'K1', 'K2', 'K3', 'K4', 'LEVEL', 'PAN'],
      'División': ['1/32', '1/16', '1/8T', '1/8', '3/16', '1/4', '3/8', '1/2'],
    };
    final values = raw.cast<int>();
    return Wrap(
      alignment: WrapAlignment.spaceEvenly,
      runSpacing: 8,
      children: [
        for (final (i, name) in names.indexed)
          _Dial(
            name: name,
            value: values[i],
            options: labels[name],
            edit: enabled || field == 'fx'
                ? (v) => _edit(
                    field,
                    name,
                    values[i],
                    initial: v,
                    group: values,
                    index: i,
                    options: labels[name],
                  )
                : null,
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: (event) {
      _pointers.add(event.pointer);
      _multiTouch = _pointers.length > 1;
    },
    onPointerUp: _release,
    onPointerCancel: _release,
    child: _panels(context),
  );

  void _release(PointerEvent event) {
    _pointers.remove(event.pointer);
    if (_multiTouch && _pointers.isEmpty) {
      // Finish dispatching the final up event before accepting gestures.
      Future.microtask(() {
        if (_pointers.isEmpty) _multiTouch = false;
      });
    }
  }

  Widget _panels(BuildContext context) {
    final d = _Diagnosis(mixer.info, id, mixer.section);
    final l = d.layer;
    final int? bank = mixer.info['fx_index'];
    final instruments = music['instruments'] as List;
    final fx = bank != null && bank >= 0 && bank < instruments.length
        ? instruments[bank]['fx'] as List?
        : null;
    Widget flag(String field, String label) {
      final bool on = l![field];
      return FilterChip(
        label: Text(label),
        selected: on,
        onSelected: enabled
            ? (v) => _edit(
                field,
                label,
                on ? 1 : 0,
                initial: v ? 1 : 0,
                flag: true,
              )
            : null,
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _panel(
          l == null
              ? 'Mezcla'
              : 'Capa ${_id(id)} · ${l['instrument'] ?? 'Código ${l['part']}'}',
          [
            Text('${mixer.revision} · ${d.pass}'),
            Text(d.verdict, style: Theme.of(context).textTheme.titleMedium),
            OutlinedButton(
              onPressed: () => showMixerDiagnosis(
                context,
                info: mixer.info,
                layer: id,
                section: mixer.section,
                output: mixer.output,
              ),
              child: const Text('¿Por qué no suena?'),
            ),
            if (!enabled)
              const Text(
                'Capas desactivadas · sólo consulta. Se usa el instrumento actual sin máscaras.',
              ),
            if (l != null) ...[
              Wrap(
                spacing: 8,
                children: [flag('solo', 'Solo'), flag('mute', 'Silencio')],
              ),
              Text(d.priority),
              _Dial(
                name: 'Volumen',
                value: d.volume,
                fader: true,
                edit: enabled
                    ? (v) => _edit('volume', 'Volumen', d.volume, initial: v)
                    : null,
              ),
              const Text(
                'Solo afecta a la escucha y a la entrega. No cambia las partes.',
              ),
            ],
            const Divider(),
            Text('Sin capa · ${_attacks(d.free)} · sin máscaras'),
          ],
        ),
        if (l != null) ...[
          _panel('Sonido · LOOP y STEP', [
            OutlinedButton(
              onPressed: enabled
                  ? () => _edit('part', 'Instrumento', l['part'])
                  : null,
              child: Text(
                'Instrumento y algoritmo · ${l['instrument'] ?? l['part']}',
              ),
            ),
            const Text('K1–K4 · 0–100 · toca o arrastra en vertical'),
            _group('knobs', l['knobs'], ['K1', 'K2', 'K3', 'K4']),
          ]),
          _panel('ENV · Envolvente', [
            _Envelope((l['adsr'] as List).cast<int>()),
            const Text('ADSR · 0–100 · sin escala temporal'),
            _group('adsr', l['adsr'], [
              'Ataque',
              'Caída',
              'Sostenimiento',
              'Liberación',
            ]),
          ]),
          _panel('LFO · Modulación', [
            const Text('Frecuencia y profundidad · 0–100'),
            _group('lfo', l['lfo'], [
              'Forma',
              'Frecuencia',
              'Profundidad',
              'Destino',
            ]),
          ]),
        ],
        _panel('FX · Mezcla completa', [
          if (fx == null)
            const Text('Sin banco activo · sólo consulta')
          else ...[
            Text('Banco ${bank! + 1} · 0–100 · tono neutro 50'),
            _group('fx', fx, ['Eco', 'División', 'Espacio', 'Tono']),
          ],
        ]),
      ],
    );
  }
}
