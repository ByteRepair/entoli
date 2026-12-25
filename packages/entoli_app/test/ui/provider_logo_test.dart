import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/provider_logo.dart";
import "package:entoli_core/view/theme.dart" show entoliTheme;
import "package:entoli_core/view/widgets/provider_logo.dart";
import "package:entoli_app/data/builtin/llm/providers/presets.dart";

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
    final config = llmProviderPresets.first.config;
    expect(OpenAiCompatibleProvider(config).logo, ProviderLogo.generic);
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
      expect(
        find.byType(ProviderLogoMark),
        findsNWidgets(ProviderLogo.values.length * 2),
      );
    }
  });
}
