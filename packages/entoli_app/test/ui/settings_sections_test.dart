import "package:entoli_app/app/settings/advanced.dart";
import "package:entoli_app/ui/settings/settings_category.dart";
import "package:entoli_app/ui/settings/settings_part_page.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";

import "../harness.dart";

/// A section of rows, of which only those [built] are built at all.
class _Rows extends StatelessWidget {
  const _Rows({required this.built});

  final bool built;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      const Text("Rows header"),
      if (built)
        const Filtered(
          part: SettingsRow([AdvancedSetting(SettingKeys.environment)]),
          child: Text("A row"),
        ),
    ],
  );
}

class _Page extends SettingsCategoryPage {
  const _Page({required this.built, this.scrolls = true});

  final bool built;

  @override
  final bool scrolls;

  @override
  SettingsCategory get category => SettingsCategory.general;

  @override
  List<SettingsSection> get sections => [
    if (scrolls) const SettingsSection("plain", Text("Plain")),
    SettingsSection.ofRows("rows", _Rows(built: built)),
  ];
}

void main() {
  late TestApp app;
  tearDown(() => app.dispose());

  testWidgets("a section of rows none of which is built takes no room", (
    tester,
  ) async {
    app = TestApp.create(showAdvanced: true);
    await app.pump(tester, const _Page(built: false));
    expect(find.text("Plain"), findsOneWidget);
    expect(find.text("Rows header"), findsNothing);
    expect(find.byType(Divider), findsNothing);
  });

  testWidgets("one with a row drawn is drawn, divider and all", (tester) async {
    app = TestApp.create(showAdvanced: true);
    await app.pump(tester, const _Page(built: true));
    expect(find.text("Rows header"), findsOneWidget);
    expect(find.text("A row"), findsOneWidget);
    expect(find.byType(Divider), findsOneWidget);
  });

  /// The count a screen reader is given, off the list's own node.
  int count(WidgetTester tester) {
    var node = tester.getSemantics(find.text("Plain"));
    while (node.scrollChildCount == null) {
      node = node.parent!;
    }
    return node.scrollChildCount!;
  }

  testWidgets("a screen reader leaves out a section of rows none of which is "
      "built", (tester) async {
    final semantics = tester.ensureSemantics();
    app = TestApp.create(showAdvanced: true);
    await app.pump(tester, const _Page(built: false));
    expect(count(tester), 1);
    semantics.dispose();
  });

  testWidgets("opening a page counts its sections without building twice", (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    var builds = 0;
    debugOnRebuildDirtyWidget = (element, _) {
      if ("${element.widget.runtimeType}" == "_SectionList") builds++;
    };
    addTearDown(() => debugOnRebuildDirtyWidget = null);
    app = TestApp.create(showAdvanced: true);
    await app.pump(tester, const _Page(built: true));
    expect(builds, 1);
    expect(count(tester), 2);
    semantics.dispose();
  });

  testWidgets("a page that scrolls itself cannot be a section of rows", (
    tester,
  ) async {
    app = TestApp.create(showAdvanced: true);
    await app.pump(tester, const _Page(built: true, scrolls: false));
    expect(tester.takeException(), isAssertionError);
  });
}
