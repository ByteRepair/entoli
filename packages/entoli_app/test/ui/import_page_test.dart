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
import "package:entoli_app/ui/widgets/checkbox_card.dart";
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
  ImportChoice? lastChoice;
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
  Future<KindReport> importChats(ImportChoice choice) =>
      _report(ImportKind.chats, choice, imported: 2, projects: 1);

  @override
  Future<KindReport> importInstructions(ImportChoice choice) =>
      _report(ImportKind.instructions, choice);

  @override
  Future<KindReport> importSkills(ImportChoice choice) =>
      _report(ImportKind.skills, choice, imported: 1);

  @override
  Future<KindReport> importAgents(ImportChoice choice) =>
      _report(ImportKind.agents, choice);

  @override
  Future<KindReport> importMcpServers(ImportChoice choice) =>
      _report(ImportKind.mcpServers, choice);

  Future<KindReport> _report(
    ImportKind kind,
    ImportChoice choice, {
    int imported = 0,
    int projects = 0,
  }) async {
    lastChoice = choice;
    called.add(kind);
    if (!choice.includes(kind)) return KindReport(kind: kind);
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
          codex = _FakeSource(
            context,
            ImportTool.codex,
            projects: const [
              ImportedProject(folder: "/work/site", name: "site"),
            ],
          );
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

  testWidgets("the page scans on open and the review follows the ticks", (
    tester,
  ) async {
    makeApp();
    await app.pump(tester, const ImportPage());
    await settleIo(tester);

    // Every source is scanned as the page opens, ticked or not.
    expect(claude.scans, 1);
    expect(codex.scans, 1);
    expect(find.text("3 chats"), findsNothing);
    expect(find.textContaining("3 chats"), findsNWidgets(2));
    // Nothing to review until a card is ticked.
    expect(find.text("What to import"), findsNothing);

    final claudeCard = find.widgetWithText(CheckboxCard, "Claude");
    await tester.tap(claudeCard);
    await tester.pump();
    expect(find.text("What to import"), findsOneWidget);
    // Each kind is numbered.
    expect(find.text("3 chats"), findsOneWidget);
    expect(find.text("0 instructions"), findsOneWidget);
    expect(find.text("1 skill"), findsOneWidget);
    expect(find.text("0 MCP servers"), findsOneWidget);
    // The project list shows the folder's name.
    expect(find.text("app"), findsOneWidget);
    expect(find.text("/work/app"), findsOneWidget);

    // Unticking filters the review without scanning again.
    await tester.tap(claudeCard);
    await tester.pump();
    expect(find.text("What to import"), findsNothing);
    expect(claude.scans, 1);
  });

  testWidgets("review trims the run, report shows", (tester) async {
    makeApp();
    await app.pump(tester, const ImportPage());
    await settleIo(tester);

    await tester.tap(find.widgetWithText(CheckboxCard, "Claude"));
    await tester.pump();

    // Untick Chats: the run leaves them out.
    await tester.tap(find.text("3 chats"));
    await tester.pump();
    final importButton = find.widgetWithText(FilledButton, "Import");
    await tester.ensureVisible(importButton);
    await tester.pumpAndSettle();
    await tester.tap(importButton);
    await settleIo(tester);
    expect(claude.lastChoice?.chats, isFalse);
    expect(claude.lastChoice?.skillsAgents, isTrue);
    // Only the ticked source ran.
    expect(codex.called, isEmpty);
    // The scan's counts went with the run.
    expect(find.textContaining("3 chats"), findsNothing);

    // Chats were left out, so only the one skill imported.
    expect(find.textContaining("1 imported"), findsWidgets);
    expect(find.widgetWithText(FilledButton, "Done"), findsOneWidget);
    // The report stands alone: the section heading and cards are gone.
    expect(find.byType(CheckboxCard), findsNothing);
    expect(find.text("Import from other tools"), findsOneWidget);
  });

  testWidgets("a kind that fails is named under the tool and the rest run", (
    tester,
  ) async {
    makeApp(failKinds: {ImportKind.chats});
    await app.pump(tester, const ImportPage());
    await settleIo(tester);

    await tester.tap(find.widgetWithText(CheckboxCard, "Claude"));
    await tester.pump();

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
    await settleIo(tester);

    await tester.tap(find.widgetWithText(CheckboxCard, "Claude"));
    await tester.pump();
    await tester.tap(find.widgetWithText(CheckboxCard, "Codex"));
    await tester.pump();

    final issue = find.textContaining("Bad state: claude scan failed");
    expect(issue, findsOneWidget);
    expect(
      find.ancestor(of: issue, matching: find.byType(ErrorMessageText)),
      findsOneWidget,
    );
    expect(
      find.ancestor(of: issue, matching: find.byType(SelectionArea)),
      findsOneWidget,
    );
    expect(find.text("Could not read"), findsOneWidget);
    expect(find.text("3 chats"), findsOneWidget);
  });

  testWidgets("what to import is split by source, not shared", (tester) async {
    makeApp();
    await app.pump(tester, const ImportPage());
    await settleIo(tester);

    final claudeCard = find.widgetWithText(CheckboxCard, "Claude");
    await tester.tap(claudeCard);
    await tester.pump();
    await tester.tap(find.widgetWithText(CheckboxCard, "Codex"));
    await tester.pump();

    // Each card and each review row carries its own counts.
    expect(find.textContaining("3 chats"), findsNWidgets(4));
    expect(find.text("3 chats"), findsNWidgets(2));
    // Each source lists its own project.
    expect(find.text("app"), findsOneWidget);
    expect(find.text("site"), findsOneWidget);

    // Unticking a card drops its group at once, without scanning again.
    await tester.tap(claudeCard);
    await tester.pump();
    expect(find.text("app"), findsNothing);
    expect(find.text("site"), findsOneWidget);
    expect(find.text("3 chats"), findsOneWidget);
    expect(claude.scans, 1);

    // Tick it back, then untick Chats under Claude: Codex's tick is its own.
    await tester.tap(claudeCard);
    await tester.pump();
    await tester.tap(find.text("3 chats").first);
    await tester.pump();
    final importButton = find.widgetWithText(FilledButton, "Import");
    await tester.ensureVisible(importButton);
    await tester.pumpAndSettle();
    await tester.tap(importButton);
    await settleIo(tester);

    expect(claude.lastChoice?.chats, isFalse);
    expect(codex.lastChoice?.chats, isTrue);
    expect(codex.lastChoice?.skillsAgents, isTrue);
  });

  testWidgets("scanning holds the cards until it answers", (tester) async {
    final gate = Completer<void>();
    makeApp(scanGate: gate);
    await app.pump(tester, const ImportPage(), settle: false);
    await tester.pump();

    expect(find.text("Scanning…"), findsOneWidget);
    final card = find.widgetWithText(CheckboxCard, "Claude");
    expect(tester.widget<CheckboxCard>(card).enabled, isFalse);

    gate.complete();
    await settleIo(tester);
    expect(find.text("Scanning…"), findsNothing);
    expect(find.textContaining("3 chats"), findsNWidgets(2));
  });
}
