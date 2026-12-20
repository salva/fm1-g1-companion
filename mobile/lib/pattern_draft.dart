part of 'pattern_editor.dart';

class _Field {
  const _Field(this.label, this.initial, this.min, this.max) : options = null;
  const _Field.choice(this.label, this.initial, this.options)
    : min = 0,
      max = 0;
  final String label;
  final int initial, min, max;
  final Map<int, String>? options;
}

/// Keep raw input (including incomplete numbers) on the dialog route.
class _Draft extends StatefulWidget {
  const _Draft({
    required this.title,
    required this.scope,
    required this.fields,
    required this.confirm,
    required this.validate,
    required this.preview,
    required this.current,
    required this.inserting,
    required this.store,
    required this.saved,
  });
  final String title, scope, confirm;
  final Map<String, _Field> fields;
  final String? Function(_Json)? validate;
  final String Function(_Json)? preview;
  final bool Function() current;
  final bool inserting;
  final DraftStore store;
  final Map<String, String> saved;
  @override
  State<_Draft> createState() => _DraftState();
}

class _DraftState extends State<_Draft> {
  late final values = <String, String>{
    for (final e in widget.fields.entries) e.key: '${e.value.initial}',
    ...widget.saved,
  };
  bool get dirty =>
      widget.fields.entries.any((e) => values[e.key] != '${e.value.initial}');
  bool discarding = false, closed = false;
  String? error;

  void close([_Json? result]) {
    if (closed) return;
    widget.store.clear();
    closed = true;
    Navigator.pop(context, result);
  }

  Future<void> cancel() async {
    if (!dirty) {
      close();
      return;
    }
    if (discarding) return;
    discarding = true;
    final discard = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: const Text('¿Descartar borrador?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Seguir editando'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Descartar'),
          ),
          if (widget.current())
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Aplicar'),
            ),
        ],
      ),
    );
    discarding = false;
    if (!mounted) return;
    if (discard == true) close();
    if (discard == false) submit();
  }

  void submit() {
    final data = <String, int>{};
    for (final e in widget.fields.entries) {
      final f = e.value;
      final value = int.tryParse(values[e.key]!, radix: 10);
      if (value == null ||
          !(f.options?.containsKey(value) ??
              (value >= f.min && value <= f.max))) {
        setState(
          () => error = f.options == null
              ? '${f.label}: usa ${f.min}–${f.max}.'
              : 'Elige un destino disponible.',
        );
        return;
      }
      data[e.key] = value;
    }
    final problem = !widget.current()
        ? 'Cambió la revisión o la capa. Vuelve a abrir la edición.'
        : !widget.inserting &&
              data.isNotEmpty &&
              widget.fields.entries.every((e) => data[e.key] == e.value.initial)
        ? 'No hay cambios.'
        : widget.validate?.call(data);
    if (problem != null) {
      setState(() => error = problem);
      return;
    }
    close(data);
  }

  void update(String key, String text) => setState(() {
    values[key] = text;
    if (widget.current()) widget.store.update(values);
    error = null;
  });

  Widget field(String key, _Field f) {
    if (f.options case final options?) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(f.label),
          if (!options.containsKey(int.tryParse(values[key]!)))
            const Text(
              'Capa inexistente o sin instrumento. Elige otro destino.',
            ),
          Wrap(
            spacing: 8,
            children: [
              for (final e
                  in (options.entries.toList()
                    ..sort((a, b) => a.key.compareTo(b.key))))
                ChoiceChip(
                  label: Text(e.value),
                  selected: values[key] == '${e.key}',
                  onSelected: (_) => update(key, '${e.key}'),
                ),
            ],
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('${f.label} · ${f.min}–${f.max}'),
        Semantics(
          label: f.label,
          child: TextFormField(
            key: ValueKey(key),
            initialValue: values[key],
            keyboardType: TextInputType.numberWithOptions(signed: f.min < 0),
            decoration: const InputDecoration(border: OutlineInputBorder()),
            onChanged: (v) => update(key, v),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => PopScope<_Json>(
    canPop: !dirty,
    onPopInvokedWithResult: (popped, _) {
      if (!popped) cancel();
    },
    child: Dialog(
      insetPadding: const EdgeInsets.all(12),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.title, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            Text(widget.scope),
            if (widget.store.warning case final message?)
              Semantics(liveRegion: true, child: Text(message)),
            for (final e in widget.fields.entries) ...[
              const SizedBox(height: 12),
              field(e.key, e.value),
            ],
            if (widget.preview != null &&
                widget.fields.entries.every(
                  (e) =>
                      e.value.options?.containsKey(
                        int.tryParse(values[e.key]!),
                      ) ==
                      true,
                ))
              Semantics(
                liveRegion: true,
                child: Text(
                  widget.preview!({
                    for (final e in values.entries) e.key: int.parse(e.value),
                  }),
                ),
              ),
            if (error != null)
              Semantics(
                liveRegion: true,
                child: Text(
                  error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            const SizedBox(height: 16),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              runSpacing: 8,
              children: [
                TextButton(onPressed: cancel, child: const Text('Cancelar')),
                FilledButton(onPressed: submit, child: Text(widget.confirm)),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}
