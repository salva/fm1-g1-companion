import 'package:material_ui/material_ui.dart';

import 'transport.dart';

/// Repaint without rebuilding controls, moving selection or taking focus.
class Playhead extends CustomPainter {
  Playhead(this.clock, {this.pattern = false, this.offset = 0})
    : super(repaint: clock);
  final Transport clock;
  final bool pattern;
  final double offset;
  @override
  void paint(Canvas canvas, Size size) {
    if (clock.frames == 0 ||
        clock.state == TransportState.stopped ||
        size.width <= offset) {
      return;
    }
    final position = clock.position / clock.frames;
    final fraction = pattern && position < 1
        ? (position * clock.parts) % 1
        : position;
    final x = offset + fraction * (size.width - offset);
    final pen = Paint()
      ..color = const Color(0xffdf4b16)
      ..strokeWidth = 2;
    canvas.drawLine(Offset(x, 0), Offset(x, size.height), pen);
    canvas.drawPath(
      Path()
        ..moveTo(x - 6, 0)
        ..lineTo(x + 6, 0)
        ..lineTo(x, 9)
        ..close(),
      pen,
    );
  }

  @override
  bool shouldRepaint(Playhead old) =>
      clock != old.clock || offset != old.offset || pattern != old.pattern;
}
