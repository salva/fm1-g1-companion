import 'package:material_ui/material_ui.dart';

import 'session.dart';

/// One shared bank of eight positions per step, including unlayered notes.
class StepGrid extends StatefulWidget {
  const StepGrid({
    required this.music,
    required this.count,
    required this.layer,
    required this.submit,
    super.key,
  });
  final Json music;
  final int count, layer;
  final ValueChanged<List<String>> submit;
  @override
  State<StepGrid> createState() => _StepGridState();
}

class _StepGridState extends State<StepGrid> {
  int page = 0;
  bool velocity = false;
  Future<void> edit(int step, int slot, Json? note) async {
    final layers = (widget.music['layers'] as List).where(
      (l) => widget.music['layers_enabled'] == true,
    );
    final targets = {
      0: 'Instrumento actual',
      for (final l in layers)
        l['id'] as int: '${l["id"]} · ${l["instrument"] ?? "Desconocido"}',
    };
    int owner = note?['layer'] ?? widget.layer;
    final form = GlobalKey<FormState>();
    final values = <String, int>{
      'note': note?['note'] ?? 60,
      'velocity': note?['velocity'] ?? 100,
    };
    final result = await showDialog<List<String>>(
      context: context,
      builder: (ctx) {
        Widget field(String key, String label, int min) => TextFormField(
          initialValue: '${values[key]}',
          decoration: InputDecoration(labelText: label),
          keyboardType: TextInputType.number,
          onChanged: (v) => values[key] = int.tryParse(v) ?? -1,
          validator: (_) =>
              values[key]! < min || values[key]! > 127 ? 'Usa $min–127' : null,
        );
        return AlertDialog(
          title: Text('Paso $step · Posición $slot'),
          content: SingleChildScrollView(
            child: Form(
              key: form,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<int>(
                    initialValue: targets.containsKey(owner) ? owner : null,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Capa'),
                    items: [
                      for (final entry in targets.entries)
                        DropdownMenuItem(
                          value: entry.key,
                          child: Text(entry.value),
                        ),
                    ],
                    onChanged: (v) => owner = v!,
                    validator: (v) =>
                        v == null ? 'Elige una capa válida' : null,
                  ),
                  field('note', 'Nota MIDI', 0),
                  field('velocity', 'Velocidad', 1),
                ],
              ),
            ),
          ),
          actions: [
            if (note != null)
              TextButton(
                onPressed: () => Navigator.pop(ctx, ['--clear']),
                child: const Text('Vaciar'),
              ),
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () {
                if (form.currentState!.validate()) {
                  Navigator.pop(ctx, [
                    '--note',
                    '${values["note"]}',
                    '--velocity',
                    '${values["velocity"]}',
                    '--layer',
                    '$owner',
                  ]);
                }
              },
              child: Text(note == null ? 'Añadir' : 'Sustituir'),
            ),
          ],
        );
      },
    );
    if (result != null && mounted) {
      widget.submit(['--step', '$step', '--slot', '$slot', ...result]);
    }
  }

  @override
  Widget build(BuildContext context) {
    final notes = <int, Json>{
      for (final n in widget.music['steps'])
        n['step'] * 8 + n['slot'] as int: n,
    };
    final start = page * 16;
    final active = widget.music['mode'] == 'step';
    Widget cell(int i, int slot) {
      final n = notes[i * 8 + slot];
      final owner = n == null
          ? ''
          : n['layer'] == 0
          ? 'Actual'
          : 'C${n["layer"]}';
      final hidden = i >= widget.count;
      final title = 'Paso ${i + 1} · Posición ${slot + 1}';
      return Padding(
        padding: const EdgeInsets.all(2),
        child: OutlinedButton(
          style: OutlinedButton.styleFrom(
            padding: const EdgeInsets.symmetric(vertical: 6),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(5),
            ),
            backgroundColor: hidden
                ? const Color(0xffe6e6e6)
                : n != null
                ? const Color(0xffc7ece1)
                : Colors.white,
            disabledForegroundColor: const Color(0xff394640),
          ),
          onPressed: active && !hidden ? () => edit(i + 1, slot + 1, n) : null,
          child: Text(
            n == null
                ? (hidden ? '×' : '–')
                : '${n[velocity ? "velocity" : "note"]}\n$owner',
            textAlign: TextAlign.center,
            semanticsLabel:
                '$title · ${n == null ? "Vacía" : "$owner, nota ${n["note"]}, velocidad ${n["velocity"]}"}${hidden ? " · Oculta" : ""}',
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (int p = 0; p < 4; p++)
              ChoiceChip(
                label: Text('${16 * p + 1}–${16 * p + 16}'),
                selected: page == p,
                onSelected: (_) => setState(() => page = p),
              ),
            FilterChip(
              label: const Text('Ver velocidad'),
              selected: velocity,
              onSelected: (v) => setState(() => velocity = v),
            ),
          ],
        ),
        Text(
          '${widget.count} pasos activos · ${notes.keys.where((k) => k ~/ 8 >= widget.count).length} notas ocultas · 8 posiciones por paso',
        ),
        LayoutBuilder(
          builder: (context, box) {
            final minWidth =
                52 * MediaQuery.textScalerOf(context).scale(14) / 14;
            final width = (box.maxWidth / 17)
                .clamp(minWidth, minWidth * 1.5)
                .toDouble();
            return SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Table(
                defaultColumnWidth: FixedColumnWidth(width),
                defaultVerticalAlignment: TableCellVerticalAlignment.fill,
                children: [
                  TableRow(
                    children: [
                      for (int j = 0; j <= 16; j++)
                        TableCell(
                          verticalAlignment: TableCellVerticalAlignment.middle,
                          child: Center(
                            child: Text(j == 0 ? 'Pos.' : '${start + j}'),
                          ),
                        ),
                    ],
                  ),
                  for (int k = 0; k < 8; k++)
                    TableRow(
                      children: [
                        Center(child: Text('${k + 1}')),
                        for (int j = start; j < start + 16; j++)
                          TableCell(
                            verticalAlignment:
                                TableCellVerticalAlignment.middle,
                            child: cell(j, k),
                          ),
                      ],
                    ),
                ],
              ),
            );
          },
        ),
      ],
    );
  }
}
