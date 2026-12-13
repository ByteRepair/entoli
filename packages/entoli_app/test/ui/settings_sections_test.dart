import "package:entoli_app/app/settings/advanced.dart";
import "package:entoli_app/providers.dart" show appSettingsProvider;
import "package:entoli_app/ui/settings/advanced_row.dart";
import "package:entoli_app/ui/settings/settings_category.dart";
import "package:entoli_app/ui/settings/settings_part_page.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/transcript/reader.dart" show SettingReader;
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";

import "../harness.dart";

/// An advanced row, drawn while Advanced Settings is shown or it is changed.
class _AdvancedRow extends SettingsRowWidget {
  const _AdvancedRow();

  @override
  List<AdvancedValue> get values => const [
    AdvancedSetting(SettingKeys.environment),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) => AdvancedRow(
    title: "Advanced row",
    values: values,
    at: at,
    child: const Text("Advanced row"),
  );
}

/// A row this device cannot do.
class _UnsupportedRow extends SettingsRowWidget {
  const _UnsupportedRow();

  @override
  List<AdvancedValue> get values => const [
    AdvancedSetting(SettingKeys.autoMemory),
  ];

  @override
  bool supported(SettingReader reader) => false;

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      const Text("Unsupported row");
}

Widget _header(BuildContext context) => const Text("Rows header");

class _Page extends SettingsCategoryPage {
  const _Page();

  @override
  SettingsCategory get category => SettingsCategory.general;

  @override
  List<SettingsSection> get sections => const [
    SettingsSection("plain", Text("Plain")),
    SettingsSection.ofRows(
      "rows",
      header: _header,
      rows: [_AdvancedRow(), _UnsupportedRow()],
    ),
  ];
}

/// A section with state of its own, to see it kept.
class _Kept extends StatefulWidget {
  const _Kept();

  @override
  State<_Kept> createState() => _KeptState();
}

class _KeptState extends State<_Kept> {
  @override
  Widget build(BuildContext context) => const Text("Kept");
}

/// The rows section first, so its coming moves the one after it.
class _RowsFirstPage extends SettingsCategoryPage {
  const _RowsFirstPage();

  @override
  SettingsCategory get category => SettingsCategory.general;

  @override
  List<SettingsSection> get sections => const [
    SettingsSection.ofRows("rows", header: _header, rows: [_AdvancedRow()]),
    SettingsSection("kept", _Kept()),
  ];
}

void main() {
  late TestApp app;
  tearDown(() => app.dispose());

  /// The count a screen reader is given, off the list's own node.
  int count(WidgetTester tester) {
    var node = tester.getSemantics(find.text("Plain"));
    while (node.scrollChildCount == null) {
      node = node.parent!;
    }
    return node.scrollChildCount!;
  }

  testWidgets("a section of rows none of which is drawn is left out, with "
      "its divider", (tester) async {
    final semantics = tester.ensureSemantics();
    app = TestApp.create(showAdvanced: null);
    await app.pump(tester, const _Page());
    expect(find.text("Plain"), findsOneWidget);
    expect(find.text("Rows header"), findsNothing);
    expect(find.byType(Divider), findsNothing);
    expect(count(tester), 1);
    semantics.dispose();
  });

  testWidgets("one with a row drawn is drawn, divider and all, and a row the "
      "device cannot do is not built", (tester) async {
    final semantics = tester.ensureSemantics();
    app = TestApp.create(showAdvanced: true);
    await app.pump(tester, const _Page());
    expect(find.text("Rows header"), findsOneWidget);
    expect(find.text("Advanced row"), findsOneWidget);
    expect(find.text("Unsupported row"), findsNothing);
    expect(find.byType(Divider), findsOneWidget);
    expect(count(tester), 2);
    semantics.dispose();
  });

  testWidgets("a section coming before another leaves its state alone", (
    tester,
  ) async {
    app = TestApp.create(showAdvanced: null);
    await app.pump(tester, const _RowsFirstPage());
    final before = tester.state(find.byType(_Kept));
    expect(find.text("Rows header"), findsNothing);
    await io(
      tester,
      () => app.container
          .read(appSettingsProvider.notifier)
          .put(SettingKeys.showAdvanced, true),
    );
    await tester.pumpAndSettle();
    expect(find.text("Rows header"), findsOneWidget);
    expect(tester.state(find.byType(_Kept)), same(before));
  });
}
