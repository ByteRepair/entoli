import "package:flutter/material.dart";
import "package:flutter/services.dart" show rootBundle;
import "package:flutter/foundation.dart" show LicenseRegistry;
import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/provider_logo.dart";
import "package:entoli_core/view/theme.dart" show entoliTheme;
import "package:entoli_core/view/widgets/provider_logo.dart";
import "package:entoli_app/data/builtin/llm/providers/presets.dart";

import "../fakes.dart" show bareProvider;

void main() {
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

  testWidgets("every brand mark has its artwork in the bundle", (tester) async {
    for (final logo in ProviderLogo.values) {
      for (final brightness in Brightness.values) {
        final asset = providerLogoAsset(logo, brightness: brightness);
        if (logo == ProviderLogo.generic || logo == ProviderLogo.onDevice) {
          expect(asset, isNull, reason: "$logo");
        } else {
          expect(asset, isNotNull, reason: "$logo");
          await rootBundle.load("packages/entoli_core/$asset");
        }
      }
    }
  });

  test("the licence page names the marks' owners", () async {
    registerProviderMarkNotice();
    final notice = (await LicenseRegistry.licenses.toList()).where(
      (l) => l.packages.contains("Provider marks"),
    );
    expect(notice, hasLength(1));
    expect(notice.single.paragraphs.first.text, contains("trademarks"));
  });

  testWidgets("every mark paints at a row and a card size", (tester) async {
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
      await tester.pump();
      expect(tester.takeException(), isNull);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        find.byType(ProviderLogoMark),
        findsNWidgets(ProviderLogo.values.length * 2),
      );
    }
  });
}
