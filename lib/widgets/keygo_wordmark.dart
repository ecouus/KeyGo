import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// The KEYGO wordmark: thin even strokes, wide tracking and letters left
/// open where the eye closes them, the K's arms off its stem, the E's bar
/// afloat, the Y's stem off its arms and the G's bar off its bowl.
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
  static const _tracking = 24.0;
  static const _glyphWidths = [22.0, 17.0, 24.0, 30.0, 30.0];

  /// The word's width in grid units.
  static double get gridWidth =>
      _glyphWidths.reduce((a, b) => a + b) +
      _tracking * (_glyphWidths.length - 1);

  @override
  Widget build(BuildContext context) {
    final style = DefaultTextStyle.of(context).style;
    final height = this.height ?? (style.fontSize ?? 17) * 0.72;
    final scale = height / _capHeight;
    final stroke = strokeWidth ?? 1.8;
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

    // K: the stem, then two arms off it.
    line(const [Offset(0, 0), Offset(0, 30)]);
    line(const [Offset(22, 0), Offset(7, 13)]);
    line(const [Offset(9, 17), Offset(22, 30)]);
    x += KeyGoWordmark._glyphWidths[0] + KeyGoWordmark._tracking;
    // E: its middle bar floats off the stem.
    line(const [Offset(0, 0), Offset(0, 30)]);
    line(const [Offset(0, 0), Offset(17, 0)]);
    line(const [Offset(5, 15), Offset(15, 15)]);
    line(const [Offset(0, 30), Offset(17, 30)]);
    x += KeyGoWordmark._glyphWidths[1] + KeyGoWordmark._tracking;
    // Y: the stem stops short of the arms.
    line(const [Offset(0, 0), Offset(12, 14), Offset(24, 0)]);
    line(const [Offset(12, 19), Offset(12, 30)]);
    x += KeyGoWordmark._glyphWidths[2] + KeyGoWordmark._tracking;
    // G: the bowl, open at the top right, and its bar apart from it.
    path.addArc(
      Rect.fromCircle(center: Offset(x + 15, 15), radius: 15),
      _rad(-42),
      _rad(-310),
    );
    line(const [Offset(30, 15), Offset(19, 15)]);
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
