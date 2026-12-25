import "dart:async";

import "package:flutter/foundation.dart";
import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/import/import_data.dart";
import "package:entoli_core/model/import/import_source.dart";
import "package:entoli_core/model/import/import_tool.dart";
import "package:entoli_core/model/import/import_types.dart";
import "package:entoli_core/view/chat/widgets/message_text.dart";
import "package:entoli_core/view/widgets/provider_logo.dart";
import "package:entoli_app/app/import/import_sources.dart";
import "package:entoli_app/ui/settings/import_page.dart";
import "package:entoli_app/ui/settings/settings_category.dart";
import "package:entoli_app/ui/widgets/live_log.dart";

import "../harness.dart";

class _FakeSource extends ImportSource {
  _FakeSource(
    super.context,
    this.tool, {
    this.scanGate,
    this.projects = const [],
    this.failScan = false,
    this.failKinds = const {},
  });

  @override
  final ImportTool tool;
  final Completer<void>? scanGate;
  final List<ImportedProject> projects;
  final bool failScan;
  final Set<ImportKind> failKinds;
  int scans = 0;
  ImportSelection? lastSelection;
  final called = <ImportKind>[];

  @override
  Future<ImportData> read() async => ImportData(tool: tool, root: "/root");

  @override
  Future<ImportScan> scan() async {
    scans++;
    if (scanGate != null) await scanGate!.future;
    if (failScan) throw StateError("${tool.name} scan failed");
    return [
      ToolScan(
        tool: tool,
        root: "/root",
        conversations: 3,
        projects: projects,
        skills: 1,
        alreadyImported: 1,
      ),
    ];
  }

  @override
  Future<KindReport> importChats(ImportSelection selection) =>
      _report(ImportKind.chats, selection, imported: 2, projects: 1);

  @override
  Future<KindReport> importInstructions(ImportSelection selection) =>
      _report(ImportKind.instructions, selection);

  @override
  Future<KindReport> importSkills(ImportSelection selection) =>
      _report(ImportKind.skills, selection, imported: 1);

  @override
  Future<KindReport> importAgents(ImportSelection selection) =>
      _report(ImportKind.agents, selection);

  @override
  Future<KindReport> importMcpServers(ImportSelection selection) =>
      _report(ImportKind.mcpServers, selection);

  Future<KindReport> _report(
    ImportKind kind,
    ImportSelection selection, {
    int imported = 0,
    int projects = 0,
  }) async {
    lastSelection = selection;
    called.add(kind);
    if (!selection.includes(kind)) return KindReport(kind: kind);
    if (failKinds.contains(kind)) throw StateError("${kind.name} failed");
    return KindReport(kind: kind, imported: imported, projects: projects);
  }
}

void main() {
  late TestApp app;
  late _FakeSource claude;
  late _FakeSource codex;

  void makeApp({
    Completer<void>? scanGate,
    bool claudeScanFails = false,
    Set<ImportKind> failKinds = const {},
  }) {
    app = TestApp.create(
      overrides: [
        importSourcesProvider.overrideWith((ref) {
          final context = ref.watch(importContextProvider);
          claude = _FakeSource(
            context,
            ImportTool.claude,
            scanGate: scanGate,
            projects: const [ImportedProject(folder: "/work/app", name: "app")],
            failScan: claudeScanFails,
            failKinds: failKinds,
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

    // Chats were left out, so only the one skill imported.
    expect(find.textContaining("1 imported"), findsWidgets);
    expect(find.widgetWithText(FilledButton, "Done"), findsOneWidget);
  });

  testWidgets("a kind that fails is named under the tool and the rest run", (
    tester,
  ) async {
    makeApp(failKinds: {ImportKind.chats});
    await app.pump(tester, const ImportPage());

    await tester.tap(find.text("Claude"));
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, "Scan"));
    await settleIo(tester);

    final importButton = find.widgetWithText(FilledButton, "Import");
    await tester.ensureVisible(importButton);
    await tester.pumpAndSettle();
    await tester.tap(importButton);
    await settleIo(tester);

    expect(find.text("Failed to import:"), findsOneWidget);
    expect(find.text("• Chats"), findsOneWidget);
    final failure = find.textContaining("Bad state: chats failed");
    expect(failure, findsOneWidget);
    // The chat's error red, and selectable so the text can be copied out.
    expect(
      find.ancestor(of: failure, matching: find.byType(ErrorMessageText)),
      findsOneWidget,
    );
    expect(
      find.ancestor(of: failure, matching: find.byType(SelectionArea)),
      findsOneWidget,
    );
    // The report says it; a log repeating the same lines is not drawn.
    expect(find.byType(LogPanel), findsNothing);
    // The skill still imported.
    expect(find.textContaining("1 imported"), findsWidgets);
    expect(claude.called, contains(ImportKind.skills));
  });

  testWidgets("a source that cannot scan is reported, the others still scan", (
    tester,
  ) async {
    makeApp(claudeScanFails: true);
    await app.pump(tester, const ImportPage());

    await tester.tap(find.text("Claude"));
    await tester.pump();
    await tester.tap(find.text("Codex"));
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, "Scan"));
    await settleIo(tester);

    expect(
      find.textContaining("Bad state: claude scan failed"),
      findsOneWidget,
    );
    final issue = find.textContaining("Bad state: claude scan failed");
    expect(
      find.ancestor(of: issue, matching: find.byType(ErrorMessageText)),
      findsOneWidget,
    );
    expect(
      find.ancestor(of: issue, matching: find.byType(SelectionArea)),
      findsOneWidget,
    );
    expect(find.text("Could not read"), findsOneWidget);
    expect(find.textContaining("3 chats"), findsOneWidget);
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
