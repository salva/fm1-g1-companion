part of 'pattern_editor.dart';

/// Viewport in ticks. Gestures change only the viewport, never the document.
class _Roll extends StatefulWidget {
  const _Roll({
    required this.notes,
    required this.ticks,
    required this.selected,
    required this.select,
  });
  final List<_Json> notes;
  final int ticks;
  final _Json? selected;
  final ValueChanged<_Json> select;
  @override
  State<_Roll> createState() => _RollState();
}

class _RollState extends State<_Roll> {
  double start = 0, zoom = 1, anchor = 0, initialZoom = 1;
  int fingers = 0;
  double get span => widget.ticks / zoom;
  void move(double left) => start = left.clamp(0.0, widget.ticks - span);
  void focus(double scale, double tick, double fraction) => setState(() {
    zoom = scale.clamp(1.0, 64.0);
    move(tick - span * fraction);
  });
  @override
  void didUpdateWidget(_Roll oldWidget) {
    super.didUpdateWidget(oldWidget);
    move(start);
    if (widget.selected != null && widget.selected != oldWidget.selected) {
      final int tick = widget.selected!['tick'];
      if (tick < start || tick >= start + span) move(tick - span / 4);
    }
  }

  @override
  Widget build(BuildContext context) {
    final pitches = widget.notes.map<int>((n) => n['note']);
    final low = pitches.reduce(math.min), high = pitches.reduce(math.max);
    double y(_Json n) =>
        12 + 112 * (high - n['note']) / math.max(1, high - low);
    return Column(
      children: [
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            IconButton(
              tooltip: 'Alejar',
              onPressed: zoom > 1
                  ? () => focus(zoom / 2, start + span / 2, .5)
                  : null,
              icon: const Icon(Icons.remove),
            ),
            Text('×${zoom.toStringAsFixed(1)}'),
            IconButton(
              tooltip: 'Ampliar',
              onPressed: zoom < 64
                  ? () => focus(
                      zoom * 2,
                      widget.selected?['tick']?.toDouble() ?? start + span / 2,
                      .5,
                    )
                  : null,
              icon: const Icon(Icons.add),
            ),
            IconButton(
              tooltip: 'Ticks anteriores',
              onPressed: start > 0
                  ? () => setState(() => move(start - span * .75))
                  : null,
              icon: const Icon(Icons.chevron_left),
            ),
            IconButton(
              tooltip: 'Ticks siguientes',
              onPressed: start + span < widget.ticks
                  ? () => setState(() => move(start + span * .75))
                  : null,
              icon: const Icon(Icons.chevron_right),
            ),
          ],
        ),
        Text(
          'Ticks ${start.floor()}–${(start + span).ceil()} · MIDI $low–$high',
        ),
        LayoutBuilder(
          builder: (context, c) {
            final width = c.maxWidth;
            double x(num t) => (t - start) / span * width;
            return ExcludeSemantics(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onScaleStart: (d) {
                  fingers = d.pointerCount;
                  initialZoom = zoom;
                  anchor = start + span * d.localFocalPoint.dx / width;
                },
                onScaleUpdate: (d) {
                  final fraction = d.localFocalPoint.dx / width;
                  if (fingers != d.pointerCount) {
                    fingers = d.pointerCount;
                    initialZoom = zoom;
                    anchor = start + span * fraction;
                    return;
                  }
                  focus(initialZoom * d.scale, anchor, fraction);
                },
                onTapUp: (d) {
                  final p = d.localPosition;
                  _Json? hit;
                  double best = 20;
                  for (final n in widget.notes) {
                    final distance = (Offset(x(n['tick']), y(n)) - p).distance;
                    if (distance < best) {
                      best = distance;
                      hit = n;
                    }
                  }
                  if (hit != null) widget.select(hit);
                },
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: ColoredBox(
                    color: const Color(0xff202825),
                    child: SizedBox(
                      height: 136,
                      width: width,
                      child: Stack(
                        children: [
                          for (
                            int t = (start / 96).ceil() * 96;
                            t <= start + span;
                            t += 96
                          )
                            if (width * 96 / span >= 8 || t % 384 == 0)
                              Positioned(
                                left: x(t),
                                top: 0,
                                bottom: 0,
                                width: 1,
                                child: const ColoredBox(
                                  color: Color(0xff65776e),
                                ),
                              ),
                          for (final n in [...widget.notes, ?widget.selected])
                            if (x(n['tick']) <= width &&
                                x(n['tick'] + (n['duration'] ?? 0)) >= 0)
                              Positioned(
                                left: x(n['tick']),
                                top: y(n) - (n['release'] == null ? 8 : 4),
                                height: n['release'] == null ? 16 : 8,
                                width: n['release'] == null
                                    ? 4
                                    : math.max(
                                        4.0,
                                        n['duration'] / span * width,
                                      ),
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: n == widget.selected
                                        ? Colors.white
                                        : const Color(0xff66d8bf),
                                    border: Border.all(
                                      color: n == widget.selected
                                          ? Colors.black
                                          : const Color(0xff00695c),
                                      width: 1,
                                    ),
                                    borderRadius: BorderRadius.circular(3),
                                  ),
                                ),
                              ),
                        ],
                      ),
                    ),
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
