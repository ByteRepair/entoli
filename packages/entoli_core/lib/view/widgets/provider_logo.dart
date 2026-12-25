import "dart:math" as math;

import "package:flutter/foundation.dart"
    show LicenseEntryWithLineBreaks, LicenseRegistry;
import "package:flutter/material.dart";
import "package:flutter_svg/flutter_svg.dart";

import "../../model/log.dart" show logFailure;
import "../../model/provider_logo.dart";
import "../edition.dart" show Corners;

/// Where the marks live in this package's bundle, as the bundle keys them.
const _logos = "packages/entoli_core/assets/logos";

/// The marks in `assets/logos/` are the providers' trademarks, used only to
/// name them, and are not under the app's licence; the licence page says so.
void registerProviderMarkNotice() => LicenseRegistry.addLicense(() async* {
  yield const LicenseEntryWithLineBreaks(
    ["Provider marks"],
    "The provider logos are trademarks of their respective owners, shown only to identify the service each names.",
  );
});

/// The bundled file for [logo], or null for the two marks that belong to
/// nobody and are drawn in code: the cloud a hand-typed endpoint wears and
/// the chip of a model on this device.
///
/// The rest are the providers' own artwork, from their press and brand kits —
/// anthropic.com/press-kit, openai.com/brand, brand.github.com,
/// antigravity.google/press, t3.codes, openrouter.ai/brand, groq.com,
/// gemini.google.com, mistral.ai/brand, z.ai, ollama.com, lmstudio.ai/brand —
/// cut to the mark where a lockup is wider than a tile, and taking the kit's
/// own one-colour variant where the full-colour file needs masks or filters
/// flutter_svg does not draw. A mark a kit publishes in a single ink has two
/// files, one for each brightness, and the theme picks.
String? providerLogoAsset(ProviderLogo logo, {required Brightness brightness}) {
  final ink = brightness.name;
  return switch (logo) {
    ProviderLogo.claude => "$_logos/claude.svg",
    ProviderLogo.codex => "$_logos/codex_$ink.svg",
    ProviderLogo.copilot => "$_logos/copilot_$ink.svg",
    ProviderLogo.antigravity => "$_logos/antigravity_$ink.svg",
    ProviderLogo.t3code => "$_logos/t3code_$ink.svg",
    ProviderLogo.anthropic => "$_logos/anthropic_$ink.svg",
    ProviderLogo.openai => "$_logos/openai_$ink.svg",
    ProviderLogo.openrouter => "$_logos/openrouter_$ink.svg",
    ProviderLogo.groq => "$_logos/groq.svg",
    ProviderLogo.google => "$_logos/google.svg",
    ProviderLogo.mistral => "$_logos/mistral.svg",
    ProviderLogo.zai => "$_logos/zai.svg",
    ProviderLogo.ollama => "$_logos/ollama_$ink.svg",
    ProviderLogo.lmStudio => "$_logos/lm_studio.svg",
    ProviderLogo.onDevice || ProviderLogo.generic => null,
  };
}

/// A provider's mark on a washed tile, so the same provider reads the same
/// wherever it is named. A brand's mark is the brand's own artwork; the two
/// that are nobody's are drawn in the theme's ink.
class ProviderLogoMark extends StatelessWidget {
  const ProviderLogoMark(this.logo, {super.key, this.size = 28});

  final ProviderLogo logo;

  /// The tile's edge; the mark sits inside it.
  final double size;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final asset = providerLogoAsset(logo, brightness: theme.brightness);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(math.min(Corners.row, size * 0.34)),
      ),
      child: asset == null
          ? CustomPaint(
              painter: _DrawnMarkPainter(
                logo,
                theme.colorScheme.onSurface,
                size,
              ),
              size: Size.square(size),
            )
          : Padding(
              padding: EdgeInsets.all(size * 0.18),
              child: SvgPicture.asset(
                asset,
                excludeFromSemantics: true,
                errorBuilder: (context, error, stackTrace) {
                  logFailure(
                    "ui",
                    "could not draw the ${logo.name} mark",
                    error,
                  );
                  return const SizedBox.shrink();
                },
              ),
            ),
    );
  }
}

/// Paints the two marks that are not a brand's artwork in [ink] over a square
/// of [size].
class _DrawnMarkPainter extends CustomPainter {
  _DrawnMarkPainter(this.logo, this.ink, this.size);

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

    Offset at(double x, double y) => Offset(x * size, y * size);
    void line(double x1, double y1, double x2, double y2) =>
        canvas.drawLine(at(x1, y1), at(x2, y2), stroke);

    switch (logo) {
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
      default:
        throw StateError("$logo has its own artwork");
    }
  }

  @override
  bool shouldRepaint(_DrawnMarkPainter old) =>
      old.logo != logo || old.ink != ink || old.size != size;
}
