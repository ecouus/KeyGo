import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// The KEYGO wordmark: wide geometric capitals in thin even strokes, set
/// about two thirds of a cap height apart. The K's stem breaks where its arm runs into it
/// and its leg stands free, the E is three bars with no stem, and the G
/// closes on a short upright instead of a bar.
///
/// Drawn on a grid where a capital is 30 units tall; [height] scales it.
class KeyGoWordmark extends StatelessWidget {
  const KeyGoWordmark({super.key, this.height, this.color, this.strokeWidth});

  /// Cap height; the surrounding text's cap height when null.
  final double? height;

  /// The surrounding text's color when null.
  final Color? color;

  /// Stroke in grid units, where a capital is 30 tall.
  final double? strokeWidth;

  static const _capHeight = 30.0;
  static const _tracking = 20.0;
  static const _glyphWidths = [25.0, 25.0, 28.0, 30.0, 30.0];

  /// The word's width in grid units.
  static double get gridWidth =>
      _glyphWidths.reduce((a, b) => a + b) +
      _tracking * (_glyphWidths.length - 1);

  @override
  Widget build(BuildContext context) {
    final style = DefaultTextStyle.of(context).style;
    final height = this.height ?? (style.fontSize ?? 17) * 0.72;
    final scale = height / _capHeight;
    final stroke = strokeWidth ?? 3.0;
    // Room for the strokes' half width beyond the grid.
    final pad = stroke / 2 * scale;
    return Semantics(
      label: 'KeyGo',
      child: Padding(
        padding: EdgeInsets.all(pad),
        child: CustomPaint(
          size: Size(gridWidth * scale, height),
          painter: _WordmarkPainter(
            color: color ?? style.color ?? const Color(0xFF111111),
            stroke: stroke,
          ),
        ),
      ),
    );
  }
}

class _WordmarkPainter extends CustomPainter {
  const _WordmarkPainter({required this.color, required this.stroke});

  final Color color;
  final double stroke;

  static double _rad(double degrees) => degrees * math.pi / 180;

  static Path _word() {
    final path = Path();
    var x = 0.0;
    void line(List<Offset> points) {
      path.moveTo(x + points.first.dx, points.first.dy);
      for (final point in points.skip(1)) {
        path.lineTo(x + point.dx, point.dy);
      }
    }

    // K: the stem stops short of the arm, which runs on into the stem's
    // foot; the leg starts clear of the arm.
    line(const [Offset(0, 0), Offset(0, 18.5)]);
    line(const [Offset(24.5, 0), Offset(0, 23), Offset(0, 30)]);
    line(const [Offset(12, 16.5), Offset(25, 30)]);
    x += KeyGoWordmark._glyphWidths[0] + KeyGoWordmark._tracking;
    // E: three bars, no stem, the middle one shorter.
    line(const [Offset(0, 0), Offset(25, 0)]);
    line(const [Offset(0, 15), Offset(20, 15)]);
    line(const [Offset(0, 30), Offset(25, 30)]);
    x += KeyGoWordmark._glyphWidths[1] + KeyGoWordmark._tracking;
    // Y.
    line(const [Offset(0, 0), Offset(14, 16), Offset(28, 0)]);
    line(const [Offset(14, 16), Offset(14, 30)]);
    x += KeyGoWordmark._glyphWidths[2] + KeyGoWordmark._tracking;
    // G: the bowl, open at the top right, ends in a short upright.
    path.addArc(
      Rect.fromCircle(center: Offset(x + 15, 15), radius: 15),
      _rad(-45),
      _rad(-285),
    );
    path.lineTo(x + 15 + 15 * math.cos(_rad(30)), 15);
    x += KeyGoWordmark._glyphWidths[3] + KeyGoWordmark._tracking;
    // O.
    path.addOval(Rect.fromCircle(center: Offset(x + 15, 15), radius: 15));
    return path;
  }

  static final _path = _word();

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.height / KeyGoWordmark._capHeight;
    canvas.scale(scale);
    canvas.drawPath(
      _path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.butt
        ..strokeJoin = StrokeJoin.miter,
    );
  }

  @override
  bool shouldRepaint(_WordmarkPainter old) =>
      old.color != color || old.stroke != stroke;
}
