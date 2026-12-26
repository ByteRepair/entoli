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
    expect(_drawn(), {ProviderLogo.generic, ProviderLogo.onDevice});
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

  test("the licence page carries the marks' notice", () async {
    registerProviderMarkNotice();
    final notice = (await LicenseRegistry.licenses.toList()).where(
      (l) => l.packages.contains("Provider marks"),
    );
    expect(notice, isNotEmpty);
    expect(
      notice.first.paragraphs.first.text,
      contains("trademarks of their respective owners"),
    );
  });

  testWidgets("every mark paints at a row and a card size", (tester) async {
    final withArt = ProviderLogo.values.length - _drawn().length;
    for (final brightness in Brightness.values) {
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

/// The marks with no artwork of their own, drawn in code.
Set<ProviderLogo> _drawn() => {
  for (final logo in ProviderLogo.values)
    if (providerLogoAsset(logo, brightness: Brightness.light) == null) logo,
};

final _fill = RegExp(r'<(?:svg|path|polygon)[^>]*\bfill="([^"]+)"');

/// The luminance of each fill in [svg] that paints a shape: 0 is black, 1 is
/// white.
Iterable<double> _inks(String svg) sync* {
  for (final match in _fill.allMatches(svg)) {
    final fill = match.group(1)!;
    if (fill == "none" || fill.startsWith("url(")) continue;
    yield switch (fill) {
      "white" => 1,
      "black" => 0,
      _ => Color(
        0xFF000000 | int.parse(fill.substring(1), radix: 16),
      ).computeLuminance(),
    };
  }
}
