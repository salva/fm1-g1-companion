part of 'mixer.dart';

class _Dial extends StatefulWidget {
  const _Dial({
    required this.name,
    required this.value,
    this.options,
    this.edit,
    this.fader = false,
  });
  final String name;
  final int value;
  final List<String>? options;
  final ValueChanged<int>? edit;
  final bool fader;

  @override
  State<_Dial> createState() => _DialState();
}

class _DialState extends State<_Dial> {
  double? drag;
  int get value => drag?.round() ?? widget.value;
  int get maximum => (widget.options?.length ?? 101) - 1;

  @override
  Widget build(BuildContext context) {
    final edit = widget.edit;
    final label = widget.options?.elementAtOrNull(value) ?? '$value';
    final colors = Theme.of(context).colorScheme;
    final color = edit == null ? colors.outline : colors.primary;
    return Semantics(
      button: true,
      enabled: edit != null,
      label: widget.name,
      value: label,
      onTap: edit == null ? null : () => edit(value),
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: edit == null ? null : () => edit(value),
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(widget.name, textAlign: TextAlign.center),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onVerticalDragUpdate: edit == null
                    ? null
                    : (details) {
                        final next =
                            (drag ?? widget.value.toDouble()) -
                            details.delta.dy * maximum / 140;
                        setState(
                          () => drag = next.clamp(0, maximum).toDouble(),
                        );
                      },
                onVerticalDragCancel: () => setState(() => drag = null),
                onVerticalDragEnd: edit == null
                    ? null
                    : (_) {
                        final proposed = value;
                        setState(() => drag = null);
                        if (proposed != widget.value) edit(proposed);
                      },
                child: CustomPaint(
                  size: Size(72, widget.fader ? 112 : 68),
                  painter: _Meter(
                    value / maximum,
                    color,
                    colors.surfaceContainerHighest,
                    widget.fader,
                  ),
                ),
              ),
              Text(
                widget.fader ? '$label / 100' : label,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleMedium
                    ?.copyWith(color: color),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Meter extends CustomPainter {
  const _Meter(this.fraction, this.ink, this.track, this.fader);
  final double fraction;
  final Color ink, track;
  final bool fader;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..strokeWidth = 6
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    final center = size.center(Offset.zero);
    if (fader) {
      final start = Offset(center.dx, size.height - 10);
      final end = Offset(center.dx, 10);
      final thumb = Offset.lerp(start, end, fraction)!;
      canvas.drawLine(start, end, p..color = track);
      canvas.drawLine(start, thumb, p..color = ink);
      canvas.drawLine(
        thumb - const Offset(19, 0),
        thumb + const Offset(19, 0),
        p..strokeWidth = 10,
      );
    } else {
      final arc = Rect.fromCircle(center: center, radius: 26);
      const start = math.pi * .75, sweep = math.pi * 1.5;
      canvas.drawArc(arc, start, sweep, false, p..color = track);
      canvas.drawArc(arc, start, fraction * sweep, false, p..color = ink);
      final angle = start + fraction * sweep;
      canvas.drawLine(
        center,
        center + Offset.fromDirection(angle, 16),
        p..strokeWidth = 4,
      );
    }
  }

  @override
  bool shouldRepaint(_Meter old) =>
      fraction != old.fraction ||
      ink != old.ink ||
      track != old.track ||
      fader != old.fader;
}

class _Envelope extends StatelessWidget {
  const _Envelope(this.values);
  final List<int> values;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 84,
    width: double.infinity,
    child: CustomPaint(
      painter: _Curve(values, Theme.of(context).colorScheme.primary),
    ),
  );
}

class _Curve extends CustomPainter {
  const _Curve(this.values, this.color);
  final List<int> values;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final [a, d, s, r] = values;
    final unit = (size.width - 12) / (a + d + r + 80);
    final floor = size.height - 6;
    final level = floor - (floor - 6) * s / 100;
    final points = [
      Offset(6, floor),
      Offset(6 + a * unit, 6),
      Offset(6 + (a + d) * unit, level),
      Offset(size.width - 6 - r * unit, level),
      Offset(size.width - 6, floor),
    ];
    final path = Path()..addPolygon(points, false);
    canvas.drawPath(path, Paint()..color = color.withValues(alpha: .1));
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3,
    );
    for (final point in points) {
      canvas.drawCircle(point, 4, Paint()..color = color);
    }
  }

  @override
  bool shouldRepaint(_Curve old) => values != old.values || color != old.color;
}

class _Draft extends StatefulWidget {
  const _Draft({
    required this.title,
    required this.base,
    required this.scope,
    required this.current,
    required this.original,
    required this.initial,
    required this.palette,
    required this.options,
    required this.flag,
    required this.envelope,
    required this.index,
    required this.store,
  });
  final String title, base, scope;
  final ValueNotifier<bool> current;
  final int original;
  final String initial;
  final DraftStore store;
  final List<_Json>? palette;
  final List<String>? options;
  final bool flag;
  final List<int>? envelope;
  final int? index;

  @override
  State<_Draft> createState() => _DraftState();
}

class _DraftState extends State<_Draft> {
  late final text = TextEditingController(text: widget.initial);
  String search = '';
  bool leaving = false;
  int get maximum => widget.flag ? 1 : (widget.options?.length ?? 101) - 1;
  int? get value {
    if (!RegExp(r'^[0-9]+$').hasMatch(text.text)) return null;
    final n = int.tryParse(text.text);
    if (n == null) return null;
    if (widget.palette case final palette?) {
      return palette.any((p) => p['part'] == n) ? n : null;
    }
    return n <= maximum ? n : null;
  }

  void changed(String value) => setState(() {
    if (widget.current.value) widget.store.update({'value': value});
  });

  void select(int n) {
    text.text = '$n';
    changed(text.text);
  }

  void close([int? choice]) {
    if (widget.current.value) widget.store.clear();
    Navigator.pop(context, choice);
  }

  @override
  void dispose() {
    text.dispose();
    super.dispose();
  }

  Widget _palette(List<_Json> palette, int? n) {
    final matches = palette.where(
      (p) => (p['name'] as String).toLowerCase().contains(
        search.trim().toLowerCase(),
      ),
    );
    final selected = palette.where((p) => p['part'] == n).firstOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        Text('Selección: ${selected?['name'] ?? 'Código ${widget.original}'}'),
        TextField(
          decoration: const InputDecoration(
            hintText: 'Buscar familia o algoritmo',
          ),
          onChanged: (v) => setState(() => search = v),
        ),
        if (matches.isEmpty) const Text('Sin coincidencias'),
        Wrap(
          spacing: 6,
          children: [
            for (final p in matches)
              ChoiceChip(
                label: Text(p['name']),
                selected: p['part'] == n,
                onSelected: (_) => select(p['part']),
              ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final n = value;
    final dirty = text.text != '${widget.original}';
    final palette = widget.palette;
    final options = widget.options;
    return ValueListenableBuilder(
      valueListenable: widget.current,
      builder: (context, current, _) => PopScope<int>(
        canPop: !dirty || !current,
        onPopInvokedWithResult: (popped, _) {
          if (!popped) setState(() => leaving = true);
        },
        child: SafeArea(
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              16,
              16,
              16,
              MediaQuery.viewInsetsOf(context).bottom + 8,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 10,
                      children: [
                        Text(
                          widget.title,
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        Text('Borrador sobre ${widget.base}'),
                        Text(widget.scope),
                        if (widget.store.warning case final message?)
                          Semantics(liveRegion: true, child: Text(message)),
                        if (!current)
                          const Text(
                            'Cambió la revisión o selección. Cierra y vuelve a abrir el ajuste.',
                          )
                        else if (leaving)
                          Text('¿Descartar el borrador? Valor: ${text.text}')
                        else if (palette != null)
                          _palette(palette, n)
                        else if (widget.flag)
                          Text(n == 1 ? 'Activar' : 'Desactivar')
                        else ...[
                          if (widget.envelope != null && n != null)
                            _Envelope(
                              List.of(widget.envelope!)..[widget.index!] = n,
                            ),
                          if (options != null)
                            Wrap(
                              spacing: 6,
                              children: [
                                for (final (i, label) in options.indexed)
                                  ChoiceChip(
                                    label: Text('$i · $label'),
                                    selected: i == n,
                                    onSelected: (_) => select(i),
                                  ),
                              ],
                            ),
                          Row(
                            children: [
                              IconButton(
                                tooltip: 'Restar uno',
                                icon: const Icon(Icons.remove),
                                onPressed: n != null && n > 0
                                    ? () => select(n - 1)
                                    : null,
                              ),
                              Expanded(
                                child: TextField(
                                  controller: text,
                                  textAlign: TextAlign.center,
                                  keyboardType: TextInputType.number,
                                  decoration: InputDecoration(
                                    hintText: '0–$maximum',
                                    border: const OutlineInputBorder(),
                                  ),
                                  onChanged: changed,
                                ),
                              ),
                              IconButton(
                                tooltip: 'Sumar uno',
                                icon: const Icon(Icons.add),
                                onPressed: n != null && n < maximum
                                    ? () => select(n + 1)
                                    : null,
                              ),
                            ],
                          ),
                          Text(
                            'Entero de 0 a $maximum · guardado: ${widget.original}',
                          ),
                          if (n == null)
                            Text(
                              'Valor no admitido',
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.error,
                              ),
                            ),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  children: [
                    if (leaving && current)
                      TextButton(
                        onPressed: () => setState(() => leaving = false),
                        child: const Text('Seguir editando'),
                      ),
                    TextButton(
                      onPressed: () => close(),
                      child: Text(
                        !current
                            ? 'Cerrar'
                            : leaving
                            ? 'Descartar'
                            : 'Cancelar',
                      ),
                    ),
                    if (current)
                      FilledButton(
                        onPressed: n != widget.original && n != null
                            ? () => close(n)
                            : null,
                        child: const Text('Aplicar'),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
