import "dart:async";

import "package:flutter/foundation.dart";
import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/import/import_source.dart";
import "package:entoli_core/model/import/import_tool.dart";
import "package:entoli_core/model/import/import_types.dart";
import "package:entoli_core/view/widgets/provider_logo.dart";
import "package:entoli_app/app/import/import_sources.dart";
import "package:entoli_app/ui/settings/import_page.dart";
import "package:entoli_app/ui/settings/settings_category.dart";

import "../harness.dart";

class _FakeSource extends ImportSource {
  _FakeSource(
    super.context,
    this.tool, {
    this.scanGate,
    this.projects = const [],
  });

  @override
  final ImportTool tool;
  final Completer<void>? scanGate;
  final List<ImportedProject> projects;
  int scans = 0;
  ImportSelection? lastSelection;

  @override
  Future<ImportScan> scan() async {
    scans++;
    if (scanGate != null) await scanGate!.future;
    return ImportScan([
      ToolScan(
        tool: tool,
        root: "/root",
        conversations: 3,
        projects: projects,
        skills: 1,
        alreadyImported: 1,
      ),
    ]);
  }

  @override
  Future<ImportReport> import(ImportSelection selection) async {
    lastSelection = selection;
    return ImportReport([
      ToolReport(tool: tool, chats: 2, projects: 1, skills: 1),
    ]);
  }
}

void main() {
  late TestApp app;
  late _FakeSource claude;
  late _FakeSource codex;

  void makeApp({Completer<void>? scanGate}) {
    app = TestApp.create(
      overrides: [
        importSourcesProvider.overrideWith((ref) {
          final context = ref.watch(importContextProvider);
          claude = _FakeSource(
            context,
            ImportTool.claude,
            scanGate: scanGate,
            projects: const [ImportedProject(folder: "/work/app", name: "app")],
          );
          codex = _FakeSource(context, ImportTool.codex);
          return [claude, codex];
        }),
      ],
    );
    // Built once, so the two fakes above are there for the test to read.
    app.container.read(importSourcesProvider);
  }

  tearDown(() => app.dispose());

  testWidgets("Settings > Data opens the page on a desktop", (tester) async {
    makeApp();
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      await pumpSettings(tester, app, SettingsCategory.data);
      expect(find.text("Import from other tools"), findsNWidgets(2));

      await tester.tap(find.text("Import from other tools").last);
      await settleIo(tester);
      expect(find.byType(ImportPage), findsOneWidget);
      expect(
        tester
            .widgetList<ProviderLogoMark>(find.byType(ProviderLogoMark))
            .map((m) => m.logo),
        containsAll([ImportTool.claude.logo, ImportTool.codex.logo]),
      );
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets("a phone does not show the import section", (tester) async {
    makeApp();
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      await pumpSettings(tester, app, SettingsCategory.data);
      expect(find.text("Import from other tools"), findsNothing);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets("scan shows counts, review trims the run, report shows", (
    tester,
  ) async {
    makeApp();
    await app.pump(tester, const ImportPage());

    // Nothing ticked: Scan is off.
    final scanButton = find.widgetWithText(FilledButton, "Scan");
    expect(scanButton, findsOneWidget);
    expect(tester.widget<FilledButton>(scanButton).onPressed, isNull);

    await tester.tap(find.text("Claude"));
    await tester.pump();
    expect(tester.widget<FilledButton>(scanButton).onPressed, isNotNull);

    await tester.tap(scanButton);
    await settleIo(tester);
    expect(claude.scans, 1);
    expect(codex.scans, 0);

    expect(find.textContaining("3 chats"), findsOneWidget);
    expect(find.textContaining("1 already imported"), findsOneWidget);
    // The project list shows the folder's name.
    expect(find.text("app"), findsOneWidget);
    expect(find.text("/work/app"), findsOneWidget);

    // Untick Chats: the run leaves them out.
    await tester.tap(find.text("Chats"));
    await tester.pump();
    final importButton = find.widgetWithText(FilledButton, "Import");
    await tester.ensureVisible(importButton);
    await tester.pumpAndSettle();
    await tester.tap(importButton);
    await settleIo(tester);
    expect(claude.lastSelection?.tools, {ImportTool.claude});
    expect(claude.lastSelection?.chats, isFalse);
    expect(claude.lastSelection?.skillsAgents, isTrue);

    // Two chats, one project and one skill: four things imported.
    expect(find.textContaining("4 imported"), findsWidgets);
    expect(find.widgetWithText(FilledButton, "Done"), findsOneWidget);
  });

  testWidgets("scanning holds the buttons until it answers", (tester) async {
    final gate = Completer<void>();
    makeApp(scanGate: gate);
    await app.pump(tester, const ImportPage());

    await tester.tap(find.text("Claude"));
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, "Scan"));
    await tester.pump();

    expect(find.text("Scanning…"), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, "Scanning…"))
          .onPressed,
      isNull,
    );

    gate.complete();
    await settleIo(tester);
    expect(find.textContaining("3 chats"), findsOneWidget);
  });
}
