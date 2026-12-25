import "package:flutter/foundation.dart" show LicenseRegistry;
import "package:flutter/material.dart";
import "package:flutter/services.dart" show rootBundle;
import "package:flutter_svg/flutter_svg.dart";
import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/provider_logo.dart";
import "package:entoli_core/view/theme.dart" show entoliTheme;
import "package:entoli_core/view/widgets/provider_logo.dart";
import "package:entoli_app/data/builtin/llm/providers/presets.dart";

import "../fakes.dart" show bareProvider;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test("every offered provider has a mark of its own", () {
    for (final provider in [
      ...llmProviderPresets,
      ...cliProviderPresets,
      ...welcomeProviders,
    ]) {
      expect(
        provider.logo,
        isNot(ProviderLogo.generic),
        reason: provider.displayName,
      );
    }
  });

  test("a provider naming no mark wears the cloud fallback", () {
    expect(providerOf(bareProvider("hand-typed")).logo, ProviderLogo.generic);
  });

  test("every mark has artwork, except the two nobody's", () {
    final drawn = {
      for (final logo in ProviderLogo.values)
        if (providerLogoAsset(logo, brightness: Brightness.light) == null) logo,
    };
    expect(drawn, {ProviderLogo.generic, ProviderLogo.onDevice});
  });

  test("every brand mark's artwork decodes for each brightness", () async {
    final seen = <String>{};
    for (final logo in ProviderLogo.values) {
      for (final brightness in Brightness.values) {
        final asset = providerLogoAsset(logo, brightness: brightness);
        if (asset == null || !seen.add(asset)) continue;
        final picture = await vg.loadPicture(SvgAssetLoader(asset), null);
        expect(picture.size.isEmpty, isFalse, reason: asset);
        picture.picture.dispose();
      }
    }
  });

  test("a mark's light and dark files carry the ink of their theme", () async {
    for (final logo in ProviderLogo.values) {
      final light = providerLogoAsset(logo, brightness: Brightness.light);
      final dark = providerLogoAsset(logo, brightness: Brightness.dark);
      if (light == null || dark == null || light == dark) continue;
      final lightInks = _inks(await rootBundle.loadString(light)).toList();
      final darkInks = _inks(await rootBundle.loadString(dark)).toList();
      expect(lightInks, isNotEmpty, reason: light);
      expect(darkInks, isNotEmpty, reason: dark);
      expect(lightInks, everyElement(lessThan(0.5)), reason: light);
      expect(darkInks, everyElement(greaterThan(0.5)), reason: dark);
    }
  });

  test("the licence page names the marks' owners", () async {
    registerProviderMarkNotice();
    final notice = (await LicenseRegistry.licenses.toList()).where(
      (l) => l.packages.contains("Provider marks"),
    );
    expect(notice, isNotEmpty);
    expect(notice.first.paragraphs.first.text, contains("trademarks"));
  });

  testWidgets("every mark paints at a row and a card size", (tester) async {
    for (final brightness in Brightness.values) {
      final withArt = ProviderLogo.values
          .where(
            (logo) => providerLogoAsset(logo, brightness: brightness) != null,
          )
          .length;
      await tester.pumpWidget(
        MaterialApp(
          theme: entoliTheme(brightness),
          home: Scaffold(
            body: SingleChildScrollView(
              child: Wrap(
                children: [
                  for (final logo in ProviderLogo.values) ...[
                    ProviderLogoMark(logo, size: 18),
                    ProviderLogoMark(logo, size: 32),
                  ],
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        find.byType(ProviderLogoMark),
        findsNWidgets(ProviderLogo.values.length * 2),
      );
      expect(find.byType(SvgPicture), findsNWidgets(withArt * 2));
    }
  });
}

/// The luminance of each fill in [svg] that paints a shape: 0 is black, 1 is
/// white.
Iterable<double> _inks(String svg) sync* {
  for (final match in RegExp(
    r'<(?:svg|path|polygon)[^>]*\bfill="([^"]+)"',
  ).allMatches(svg)) {
    final fill = match.group(1)!;
    if (fill == "none" || fill.startsWith("url(")) continue;
    yield switch (fill) {
      "white" => 1,
      "black" => 0,
      _ => _luminance(int.parse(fill.substring(1), radix: 16)),
    };
  }
}

double _luminance(int rgb) {
  final r = ((rgb >> 16) & 0xff) / 255;
  final g = ((rgb >> 8) & 0xff) / 255;
  final b = (rgb & 0xff) / 255;
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}
