import "dart:math" as math;

import "package:flutter/material.dart";

import "../../model/provider_logo.dart";
import "../edition.dart" show Corners;

/// A provider's mark on a washed tile, so the same provider reads the same
/// wherever it is named. Each glyph is drawn here in ink, after the provider's
/// own mark — see `ProviderMark` in the app for why its artwork is not used.
class ProviderLogoMark extends StatelessWidget {
  const ProviderLogoMark(this.logo, {super.key, this.size = 28});

  final ProviderLogo logo;

  /// The tile's edge; the mark is drawn to the same box.
  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(math.min(Corners.row, size * 0.34)),
      ),
      child: CustomPaint(
        painter: ProviderLogoPainter(logo, scheme.onSurface, size),
        size: Size.square(size),
      ),
    );
  }
}

/// Paints one [ProviderLogo] in [ink] over a square of [size].
class ProviderLogoPainter extends CustomPainter {
  ProviderLogoPainter(this.logo, this.ink, this.size);

  final ProviderLogo logo;
  final Color ink;
  final double size;

  @override
  void paint(Canvas canvas, Size _) {
    final stroke = Paint()
      ..color = ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = size * 0.072
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;
    final fill = Paint()
      ..color = ink
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    final squared = Paint.from(stroke)..strokeCap = StrokeCap.butt;

    Offset at(double x, double y) => Offset(x * size, y * size);
    void line(double x1, double y1, double x2, double y2, [Paint? paint]) =>
        canvas.drawLine(at(x1, y1), at(x2, y2), paint ?? stroke);
    void dot(double x, double y, double r) =>
        canvas.drawCircle(at(x, y), r * size, fill);
    void ring(double x, double y, double r, [Paint? paint]) =>
        canvas.drawCircle(at(x, y), r * size, paint ?? stroke);
    Path pathOf(List<(double, double)> points, {bool close = false}) {
      final path = Path()
        ..moveTo(points.first.$1 * size, points.first.$2 * size);
      for (final (x, y) in points.skip(1)) {
        path.lineTo(x * size, y * size);
      }
      if (close) path.close();
      return path;
    }

    switch (logo) {
      // An asterisk burst: six spokes, the cardinal ones longer.
      case ProviderLogo.claude:
        for (var i = 0; i < 8; i++) {
          final angle = i * math.pi / 4;
          final r = i.isEven ? 0.28 : 0.19;
          line(0.5, 0.5, 0.5 + math.cos(angle) * r, 0.5 + math.sin(angle) * r);
        }
        dot(0.5, 0.5, 0.055);
      // A prompt: `>` and the cursor.
      case ProviderLogo.codex:
        canvas.drawPath(
          pathOf([(0.33, 0.32), (0.55, 0.5), (0.33, 0.68)]),
          stroke,
        );
        line(0.61, 0.68, 0.75, 0.68);
      // Goggles: two lenses on a strap.
      case ProviderLogo.copilot:
        ring(0.38, 0.46, 0.14);
        ring(0.62, 0.46, 0.14);
        canvas.drawArc(
          Rect.fromCircle(center: at(0.5, 0.46), radius: 0.24 * size),
          math.pi * 1.12,
          math.pi * 0.76,
          false,
          stroke,
        );
      // A triangle with a dot coming off one shoulder.
      case ProviderLogo.antigravity:
        canvas.drawPath(
          pathOf([(0.5, 0.3), (0.71, 0.68), (0.29, 0.68)], close: true),
          stroke,
        );
        dot(0.73, 0.31, 0.05);
      // Three bars of a timeline, rising in the middle.
      case ProviderLogo.t3code:
        line(0.35, 0.37, 0.35, 0.65);
        line(0.5, 0.29, 0.5, 0.71);
        line(0.65, 0.43, 0.65, 0.6);
      // An A.
      case ProviderLogo.anthropic:
        canvas.drawPath(
          pathOf([(0.34, 0.69), (0.5, 0.31), (0.66, 0.69)]),
          stroke,
        );
        line(0.41, 0.57, 0.59, 0.57);
      // Three rounded squares turned a third apart: a knot.
      case ProviderLogo.openai:
        for (var i = 0; i < 3; i++) {
          canvas.save();
          canvas.translate(0.5 * size, 0.5 * size);
          canvas.rotate(i * math.pi / 3);
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              Rect.fromCenter(
                center: Offset.zero,
                width: 0.3 * size,
                height: 0.3 * size,
              ),
              Radius.circular(0.06 * size),
            ),
            stroke,
          );
          canvas.restore();
        }
      // A route that forks.
      case ProviderLogo.openrouter:
        line(0.5, 0.7, 0.5, 0.53);
        line(0.5, 0.53, 0.37, 0.39);
        line(0.5, 0.53, 0.63, 0.39);
        dot(0.36, 0.35, 0.05);
        dot(0.64, 0.35, 0.05);
      // A bolt.
      case ProviderLogo.groq:
        canvas.drawPath(
          pathOf([
            (0.57, 0.26),
            (0.36, 0.54),
            (0.48, 0.54),
            (0.43, 0.74),
            (0.64, 0.46),
            (0.52, 0.46),
          ], close: true),
          fill,
        );
      // A four-point star.
      case ProviderLogo.google:
        final star = Path()
          ..moveTo(0.5 * size, 0.26 * size)
          ..quadraticBezierTo(0.52 * size, 0.48 * size, 0.74 * size, 0.5 * size)
          ..quadraticBezierTo(0.52 * size, 0.52 * size, 0.5 * size, 0.74 * size)
          ..quadraticBezierTo(0.48 * size, 0.52 * size, 0.26 * size, 0.5 * size)
          ..quadraticBezierTo(0.48 * size, 0.48 * size, 0.5 * size, 0.26 * size)
          ..close();
        canvas.drawPath(star, fill);
      // Three square-ended bars, like a pixel wind.
      case ProviderLogo.mistral:
        line(0.32, 0.38, 0.68, 0.38, squared);
        line(0.32, 0.5, 0.58, 0.5, squared);
        line(0.32, 0.62, 0.68, 0.62, squared);
      // A Z.
      case ProviderLogo.zai:
        line(0.34, 0.35, 0.66, 0.35);
        line(0.66, 0.35, 0.34, 0.65);
        line(0.34, 0.65, 0.66, 0.65);
      // A llama: Ollama's ears, muzzle and neck.
      case ProviderLogo.ollama:
        final neck = Path()
          ..moveTo(0.28 * size, 0.93 * size)
          ..cubicTo(
            0.26 * size,
            0.8 * size,
            0.19 * size,
            0.68 * size,
            0.19 * size,
            0.56 * size,
          )
          ..cubicTo(
            0.19 * size,
            0.38 * size,
            0.32 * size,
            0.29 * size,
            0.5 * size,
            0.29 * size,
          )
          ..cubicTo(
            0.68 * size,
            0.29 * size,
            0.81 * size,
            0.38 * size,
            0.81 * size,
            0.56 * size,
          )
          ..cubicTo(
            0.81 * size,
            0.68 * size,
            0.74 * size,
            0.8 * size,
            0.72 * size,
            0.93 * size,
          );
        // Ends on the head's own contour, which closes the ear's outline.
        final ear = Path()
          ..moveTo(0.278 * size, 0.358 * size)
          ..cubicTo(
            0.25 * size,
            0.24 * size,
            0.27 * size,
            0.08 * size,
            0.335 * size,
            0.075 * size,
          )
          ..cubicTo(
            0.395 * size,
            0.08 * size,
            0.43 * size,
            0.2 * size,
            0.423 * size,
            0.296 * size,
          );
        canvas.drawPath(neck, stroke);
        canvas.drawPath(ear, stroke);
        canvas.save();
        canvas.translate(size, 0);
        canvas.scale(-1, 1);
        canvas.drawPath(ear, stroke);
        canvas.restore();
        dot(0.325, 0.47, 0.036);
        dot(0.675, 0.47, 0.036);
        canvas.drawOval(
          Rect.fromCenter(
            center: at(0.5, 0.58),
            width: 0.23 * size,
            height: 0.16 * size,
          ),
          stroke,
        );
        dot(0.475, 0.565, 0.022);
        dot(0.525, 0.565, 0.022);
      // A cloud: the fallback for a provider naming no mark.
      case ProviderLogo.generic:
        final cloud = Path()
          ..moveTo(0.33 * size, 0.64 * size)
          ..cubicTo(
            0.24 * size,
            0.64 * size,
            0.24 * size,
            0.5 * size,
            0.35 * size,
            0.5 * size,
          )
          ..cubicTo(
            0.35 * size,
            0.36 * size,
            0.55 * size,
            0.35 * size,
            0.59 * size,
            0.46 * size,
          )
          ..cubicTo(
            0.73 * size,
            0.44 * size,
            0.76 * size,
            0.64 * size,
            0.62 * size,
            0.64 * size,
          )
          ..close();
        canvas.drawPath(cloud, stroke);
      // A screen on a stand.
      case ProviderLogo.lmStudio:
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTRB(0.29 * size, 0.33 * size, 0.71 * size, 0.6 * size),
            Radius.circular(0.05 * size),
          ),
          stroke,
        );
        line(0.5, 0.6, 0.5, 0.68);
        line(0.39, 0.68, 0.61, 0.68);
      // A chip with pins.
      case ProviderLogo.onDevice:
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTRB(0.34 * size, 0.34 * size, 0.66 * size, 0.66 * size),
            Radius.circular(0.05 * size),
          ),
          stroke,
        );
        canvas.drawRect(
          Rect.fromLTRB(0.44 * size, 0.44 * size, 0.56 * size, 0.56 * size),
          fill,
        );
        for (final p in const [0.44, 0.56]) {
          line(0.26, p, 0.34, p);
          line(0.66, p, 0.74, p);
          line(p, 0.26, p, 0.34);
          line(p, 0.66, p, 0.74);
        }
    }
  }

  @override
  bool shouldRepaint(ProviderLogoPainter old) =>
      old.logo != logo || old.ink != ink || old.size != size;
}
