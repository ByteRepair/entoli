import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/app_settings.dart";
import "package:agent_chat/providers.dart";
import "package:agent_chat/ui/settings/settings_category.dart";
import "package:agent_chat/ui/widgets/model_picker.dart";

import "../harness.dart";

void main() {
  group("the memory category", () {
    late TestApp app;

    setUp(() => app = TestApp.create());
    tearDown(() => app.dispose());

    testWidgets("holds the instructions and the auto-memory sections", (
      tester,
    ) async {
      app.seedSettings(AppSettings(autoMemory: false, memoryRecall: true));
      await pumpSettings(tester, app, SettingsCategory.memory);

      expect(find.text("Instructions"), findsOneWidget);
      expect(find.text("Auto memory"), findsOneWidget);
      // The model picker is drawn whatever the master says, and dead with it.
      final picker = find
          .ancestor(
            of: find.descendant(
              of: find.byType(ModelPicker),
              matching: find.byType(InputDecorator),
            ),
            matching: find.byType(InkWell),
          )
          .first;
      expect(tester.widget<InkWell>(picker).onTap, isNull);
      // The sub-gates are dead while the master is off.
      final switchTile = find.widgetWithText(
        SwitchListTile,
        "Recall relevant memories",
      );
      expect(tester.widget<SwitchListTile>(switchTile).onChanged, isNull);
      expect(
        app.container.read(appSettingsProvider).memoryRecall,
        isTrue,
        reason: "a dead sub-gate keeps its setting rather than clearing it",
      );
    });

    testWidgets("turning the master on offers the sub-gates", (tester) async {
      app.seedSettings(AppSettings(autoMemory: true));
      await pumpSettings(tester, app, SettingsCategory.memory);

      expect(find.text("Keep memories"), findsOneWidget);
      expect(find.text("Recall relevant memories"), findsOneWidget);
      expect(find.text("Write memories after a turn"), findsOneWidget);
      expect(find.text("Memory tools"), findsOneWidget);
    });

    testWidgets("excluded files are one pattern a line, and clear at once", (
      tester,
    ) async {
      await pumpSettings(tester, app, SettingsCategory.memory);

      await tester.tap(find.text("Excluded files"));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        ),
        " vendor/** \n\n*.lock",
      );
      await tester.tap(find.text("Save"));
      await settleIo(tester);

      expect(app.container.read(appSettingsProvider).instructionExcludes, [
        "vendor/**",
        "*.lock",
      ]);
      expect(find.text("vendor/**\n*.lock"), findsOneWidget);

      await tester.tap(find.byTooltip("Clear exclusions"));
      await settleIo(tester);
      expect(app.container.read(appSettingsProvider).instructionExcludes, []);
      expect(find.text("None"), findsOneWidget);
    });
  });
}
