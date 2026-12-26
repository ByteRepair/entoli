import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/view/widgets/provider_logo.dart";
import "package:entoli_app/data/builtin/llm/providers/presets.dart";
import "package:entoli_app/ui/settings/connect_model.dart";

import "../fakes.dart";
import "../harness.dart";

void main() {
  late TestApp app;

  tearDown(() => app.dispose());

  testWidgets("each service carries its mark; a configured one is ticked", (
    tester,
  ) async {
    app = TestApp.create(
      localModels: {"tiny"},
      localRuntime: FakeLocalRuntime(),
    );
    useWindow(tester, const Size(800, 1200));
    await io(
      tester,
      () => app.seedProviders([
        MistralProvider.preset.copyWith(id: "mistral-1", name: "Mistral"),
      ]),
    );
    await app.pump(tester, const Scaffold(body: ModelSlide()));

    expect(
      tester
          .widgetList<ProviderLogoMark>(find.byType(ProviderLogoMark))
          .map((m) => m.logo)
          .toList(),
      [
        for (final service in welcomeProviders)
          if (service.supported) service.logo,
      ],
    );

    expect(
      find.text("Sign in with a plan you already pay for"),
      findsOneWidget,
    );
    expect(find.text("Or use an API key"), findsOneWidget);
    expect(find.text("Or run a model on this device"), findsOneWidget);

    // The tick is on the Mistral row and no other service's.
    Finder rowOf(String name) =>
        find.ancestor(of: find.text(name), matching: find.byType(ListTile));
    expect(
      find.descendant(
        of: rowOf("Mistral"),
        matching: find.byIcon(Icons.check_circle),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: rowOf("Ollama Cloud"),
        matching: find.byIcon(Icons.check_circle),
      ),
      findsNothing,
    );
  });
}
