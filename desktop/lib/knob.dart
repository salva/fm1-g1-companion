import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// One drag = one revision. The parent owns the confirmed value.
class Knob extends StatefulWidget {
  const Knob(this.label, this.value, this.apply, {super.key});
  final String label;
  final int value;
  final ValueChanged<int> apply;
  @override
  State<Knob> createState() => _KnobState();
}

class _KnobState extends State<Knob> {
  double? preview;
  bool focused = false;
  int get value => preview?.round() ?? widget.value;
  void commit(int n) {
    setState(() => preview = null);
    if (n != widget.value && n >= 0 && n <= 100) widget.apply(n);
  }

  Future<void> enter() async {
    final form = GlobalKey<FormState>();
    var n = value;
    final chosen = await showDialog<int>(
      context: context,
      builder: (ctx) {
        void accept() {
          if (form.currentState!.validate()) Navigator.pop(ctx, n);
        }

        return AlertDialog(
          title: Text(widget.label),
          content: Form(
            key: form,
            child: TextFormField(
              initialValue: '$n',
              autofocus: true,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Valor · 0–100'),
              onChanged: (v) => n = int.tryParse(v) ?? -1,
              onFieldSubmitted: (_) => accept(),
              validator: (_) =>
                  n < 0 || n > 100 ? 'Usa un entero de 0 a 100' : null,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancelar'),
            ),
            FilledButton(onPressed: accept, child: const Text('Aplicar')),
          ],
        );
      },
    );
    if (mounted && chosen != null) commit(chosen);
  }

  @override
  Widget build(BuildContext context) => Semantics(
    label: widget.label,
    value: '$value',
    increasedValue: value < 100 ? '${value + 1}' : null,
    decreasedValue: value > 0 ? '${value - 1}' : null,
    slider: true,
    onTap: enter,
    onIncrease: value < 100 ? () => commit(value + 1) : null,
    onDecrease: value > 0 ? () => commit(value - 1) : null,
    child: Focus(
      onFocusChange: (v) => setState(() => focused = v),
      onKeyEvent: (_, e) {
        if (e is! KeyDownEvent) return KeyEventResult.ignored;
        if (e.logicalKey == LogicalKeyboardKey.escape && preview != null) {
          setState(() => preview = null);
        } else if (e.logicalKey == LogicalKeyboardKey.enter) {
          enter();
        } else if (e.logicalKey == LogicalKeyboardKey.arrowUp) {
          commit(value + 1);
        } else if (e.logicalKey == LogicalKeyboardKey.arrowDown) {
          commit(value - 1);
        } else {
          return KeyEventResult.ignored;
        }
        return KeyEventResult.handled;
      },
      child: Builder(
        builder: (ctx) => Tooltip(
          message: 'Arrastra arriba o abajo · Mayús para precisión · Pulsa para escribir',
          child: GestureDetector(
            excludeFromSemantics: true,
            behavior: HitTestBehavior.opaque,
            onTap: enter,
            onVerticalDragStart: (_) {
              Focus.of(ctx).requestFocus();
              preview = widget.value.toDouble();
            },
            onVerticalDragUpdate: (d) {
              if (preview != null) {
                setState(
                  () => preview =
                      (preview! -
                              d.delta.dy /
                                  (HardwareKeyboard.instance.isShiftPressed
                                      ? 6
                                      : 1.4))
                          .clamp(0, 100)
                          .toDouble(),
                );
              }
            },
            onVerticalDragCancel: () => setState(() => preview = null),
            onVerticalDragEnd: (_) {
              if (preview != null) commit(value);
            },
            child: ExcludeSemantics(
              child: Container(
                width: 60,
                padding: const EdgeInsets.symmetric(vertical: 4),
                decoration: BoxDecoration(
                  border: Border.all(
                    width: 2,
                    color: focused
                        ? const Color(0xff196acb)
                        : Colors.transparent,
                  ),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Column(
                  children: [
                    Text(widget.label),
                    CustomPaint(
                      size: const Size.square(50),
                      painter: _Dial(value),
                    ),
                    Text('$value'),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class _Dial extends CustomPainter {
  _Dial(this.value);
  final int value;
  @override
  void paint(Canvas canvas, Size size) {
    const center = Offset(25, 25),
        start = math.pi * 0.75,
        sweep = math.pi * 1.5;
    final arc = Rect.fromCircle(center: center, radius: 22);
    final pen = Paint()
      ..strokeWidth = 3
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(
      arc,
      start,
      sweep,
      false,
      pen..color = const Color(0xffcbd6d1),
    );
    final angle = sweep * value / 100;
    canvas.drawArc(
      arc,
      start,
      angle,
      false,
      pen..color = const Color(0xff00695c),
    );
    canvas.drawCircle(center, 18, Paint()..color = const Color(0xff202825));
    final axis = Offset.fromDirection(start + angle);
    canvas.drawLine(
      center + axis * 7,
      center + axis * 15,
      pen..color = Colors.white,
    );
  }

  @override
  bool shouldRepaint(_Dial old) => old.value != value;
}
