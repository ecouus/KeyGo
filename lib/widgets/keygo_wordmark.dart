import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// The KEYGO wordmark: wide geometric capitals in thin even strokes, set
/// about a cap height apart, with the E drawn as three bars and no stem.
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
  static const _tracking = 33.0;
  static const _glyphWidths = [26.0, 24.0, 32.0, 30.0, 30.0];

  /// The word's width in grid units.
  static double get gridWidth =>
      _glyphWidths.reduce((a, b) => a + b) +
      _tracking * (_glyphWidths.length - 1);

  @override
  Widget build(BuildContext context) {
    final style = DefaultTextStyle.of(context).style;
    final height = this.height ?? (style.fontSize ?? 17) * 0.72;
    final scale = height / _capHeight;
    final stroke = strokeWidth ?? 2.4;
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

    // K: the arm meets the stem below its middle; the leg springs off it.
    line(const [Offset(0, 0), Offset(0, 30)]);
    line(const [Offset(26, 0), Offset(0, 18)]);
    line(const [Offset(9, 18 - 9 * 18 / 26), Offset(26, 30)]);
    x += KeyGoWordmark._glyphWidths[0] + KeyGoWordmark._tracking;
    // E: three bars, no stem.
    line(const [Offset(0, 0), Offset(24, 0)]);
    line(const [Offset(0, 15), Offset(24, 15)]);
    line(const [Offset(0, 30), Offset(24, 30)]);
    x += KeyGoWordmark._glyphWidths[1] + KeyGoWordmark._tracking;
    // Y.
    line(const [Offset(0, 0), Offset(16, 15), Offset(32, 0)]);
    line(const [Offset(16, 15), Offset(16, 30)]);
    x += KeyGoWordmark._glyphWidths[2] + KeyGoWordmark._tracking;
    // G: the bowl, open at the top right, turning into its bar.
    path.addArc(
      Rect.fromCircle(center: Offset(x + 15, 15), radius: 15),
      _rad(-38),
      _rad(-322),
    );
    path.lineTo(x + 16, 15);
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
