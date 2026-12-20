import "package:flutter/gestures.dart" show kDoubleTapTimeout;
import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/agent_backend.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_app/ui/chat/widgets/approval_banner.dart";
import "package:entoli_app/ui/chat/widgets/prompt_pager.dart";

import "../harness.dart";

void main() {
  late TestApp app;

  setUp(() => app = TestApp.create());
  tearDown(() => app.dispose());

  Future<void> asking(WidgetTester tester, ToolApproval approval) => heldTurn(
    tester,
    app,
    event: ApprovalRequestEvent(approval),
    until: find.byType(ApprovalBanner),
  );

  const bash = ToolApproval(
    id: "call-1",
    toolName: "bash",
    argumentsJson: '{"command": "rm -rf build && cmake --build ."}',
    argumentsText: "rm -rf build && cmake --build .",
  );

  final alone = PromptPager(
    pages: const [(name: "bash", answered: false)],
    at: 0,
    onGoTo: (_) {},
  );

  // What is being consented to is the command, not the tool: a banner naming
  // only `bash` is asking to be waved through.
  testWidgets("the command is what the banner shows", (tester) async {
    await asking(tester, bash);

    expect(find.text("Run this command?"), findsOneWidget);
    expect(find.text("rm -rf build && cmake --build ."), findsOneWidget);
  });

  // A tool that words nothing is still worth showing: the arguments as they
  // came beat a banner with only a name on it.
  testWidgets("a call that words nothing falls back to its arguments", (
    tester,
  ) async {
    await asking(
      tester,
      const ToolApproval(
        id: "call-3",
        toolName: "mystery",
        argumentsJson: '{"pattern": "TODO"}',
      ),
    );

    expect(find.text('{"pattern": "TODO"}'), findsOneWidget);
  });

  testWidgets("a call with no arguments shows the name alone", (tester) async {
    await asking(tester, const ToolApproval(id: "call-4", toolName: "sync"));

    expect(find.text("Allow sync?"), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(ApprovalBanner),
        matching: find.byType(SingleChildScrollView),
      ),
      findsNothing,
    );
  });

  testWidgets("allowing and denying both reach the backend", (tester) async {
    await asking(tester, bash);

    await tester.tap(find.text("Allow"));
    await tester.pump();

    expect(app.backend.approvals.single.approvalId, "call-1");
    expect(app.backend.approvals.single.response, ApprovalResponse.allow);
    expect(find.byType(ApprovalBanner), findsNothing);
  });

  testWidgets("denying says so rather than saying nothing", (tester) async {
    await asking(tester, bash);

    await tester.tap(find.text("Deny"));
    await tester.pump();

    expect(app.backend.approvals.single.response, ApprovalResponse.deny);
    expect(find.byType(ApprovalBanner), findsNothing);
  });

  // A command of any length stays readable without the banner growing over the
  // conversation it is asking about.
  testWidgets(
    "a long command scrolls inside the banner rather than growing it",
    (tester) async {
      await asking(
        tester,
        ToolApproval(
          id: "call-2",
          toolName: "bash",
          argumentsText: List.filled(60, "echo hello").join("\n"),
        ),
      );

      final panel = find.descendant(
        of: find.byType(ApprovalBanner),
        matching: find.byType(SingleChildScrollView),
      );
      expect(
        tester.getRect(panel).height,
        lessThanOrEqualTo(ApprovalBanner.mostHeight),
      );
    },
  );

  group("several calls waiting", () {
    ToolApproval call(String id) =>
        ToolApproval(id: id, toolName: "bash", argumentsText: "echo $id");

    Future<void> askingAll(WidgetTester tester, List<String> ids) async {
      await asking(tester, call(ids.first));
      for (final id in ids.skip(1)) {
        app.backend.push(ApprovalRequestEvent(call(id)));
      }
      await pumpUntil(tester, find.text("Approval 1 of ${ids.length}"));
    }

    testWidgets("are shown one at a time, the arrows moving between them", (
      tester,
    ) async {
      await askingAll(tester, ["one", "two"]);
      expect(find.byType(ApprovalBanner), findsOneWidget);
      expect(find.text("echo one"), findsOneWidget);

      await tester.tap(find.text("Next"));
      await tester.pump();
      expect(find.text("Approval 2 of 2"), findsOneWidget);
      expect(find.text("echo two"), findsOneWidget);

      await tester.tap(find.text("Back"));
      await tester.pump();
      expect(find.text("echo one"), findsOneWidget);
    });

    testWidgets("an answer is for the call on screen, and the next follows", (
      tester,
    ) async {
      await askingAll(tester, ["one", "two", "three"]);
      await tester.tap(find.text("Next"));
      await tester.pump();

      await tester.tap(find.text("Allow"));
      await tester.pump();
      expect(app.backend.approvals.single.approvalId, "two");
      expect(find.text("echo three"), findsOneWidget);
      expect(find.text("Approval 2 of 2"), findsOneWidget);

      // The last of the list answered, the one before it is what is left,
      // with nowhere to move.
      await tester.pump(kDoubleTapTimeout);
      await tester.tap(find.text("Deny"));
      await tester.pump();
      expect(find.text("echo one"), findsOneWidget);
      expect(find.text("Next"), findsNothing);
      expect(find.text("Approval 1 of 1"), findsNothing);
    });

    testWidgets("a double click answers one call, not the next with it", (
      tester,
    ) async {
      await askingAll(tester, ["one", "two"]);

      await tester.tap(find.text("Allow"));
      await tester.pump();
      expect(find.text("echo two"), findsOneWidget);
      await tester.tap(find.text("Allow"));
      await tester.pump();
      expect(app.backend.approvals.single.approvalId, "one");

      await tester.pump(kDoubleTapTimeout);
      await tester.tap(find.text("Allow"));
      await tester.pump();
      expect(app.backend.approvals.last.approvalId, "two");
    });

    testWidgets("two sub-agents asking under one id are told apart", (
      tester,
    ) async {
      ToolApproval from(String asker) =>
          call("one").copyWith(asker: asker, argumentsText: "echo $asker");
      await asking(tester, from("s1"));
      app.backend.push(ApprovalRequestEvent(from("s2")));
      await pumpUntil(tester, find.text("Approval 1 of 2"));
      await tester.tap(find.text("Next"));
      await tester.pump();

      app.backend.push(ApprovalRequestEvent(call("three")));
      await pumpUntil(tester, find.text("Approval 2 of 3"));
      expect(find.text("echo s2"), findsOneWidget);
    });

    testWidgets("another arriving leaves the one being read", (tester) async {
      await askingAll(tester, ["one", "two"]);
      await tester.tap(find.text("Next"));
      await tester.pump();

      app.backend.push(ApprovalRequestEvent(call("three")));
      await pumpUntil(tester, find.text("Approval 2 of 3"));
      expect(find.text("echo two"), findsOneWidget);
    });
  });

  group("the two always answers", () {
    // Pumped directly: the callbacks are what these tests pin. The held-turn
    // page clips the banner's action row behind the composer's hit area at
    // the default viewport — the same row the Allow/Deny taps reach — so the
    // direct pump asks the banner alone.
    testWidgets("each always button answers with its own scope", (
      tester,
    ) async {
      final answers = <ApprovalResponse>[];
      await app.pump(
        tester,
        ApprovalBanner(
          approval: bash,
          pager: alone,
          onAllow: () {},
          onDeny: () {},
          onAlwaysAllowChat: () =>
              answers.add(ApprovalResponse.alwaysAllowChat),
          onAlwaysAllowProject: () =>
              answers.add(ApprovalResponse.alwaysAllowProject),
        ),
      );
      await tester.tap(find.text("Always in chat"));
      await tester.pump();
      await tester.tap(find.text("Always in project"));
      await tester.pump();

      expect(answers, [
        ApprovalResponse.alwaysAllowChat,
        ApprovalResponse.alwaysAllowProject,
      ]);
    });
  });

  testWidgets("the agent's description of the call is shown above it", (
    tester,
  ) async {
    await app.pump(
      tester,
      ApprovalBanner(
        approval: const ToolApproval(
          id: "call-1",
          toolName: "bash",
          argumentsJson:
              '{"command": "git commit -m wip", "description": "Commit the fix"}',
          argumentsText: "git commit -m wip",
        ),
        pager: alone,
        onAllow: () {},
        onDeny: () {},
      ),
    );
    expect(find.text("Commit the fix"), findsOneWidget);
    expect(find.text("git commit -m wip"), findsOneWidget);
  });

  group("where the rule would be written", () {
    testWidgets("a mirrored chat hides them", (tester) async {
      tester.view.physicalSize = const Size(1400, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      // The banner is answered from the other device: the rule is the home
      // device's to write, so this end offers only Allow and Deny.
      await app.pump(
        tester,
        ApprovalBanner(
          approval: bash,
          pager: alone,
          onAllow: () {},
          onDeny: () {},
        ),
      );

      expect(find.text("Always in chat"), findsNothing);
      expect(find.text("Always in project"), findsNothing);
      expect(find.text("Allow"), findsOneWidget);
      expect(find.text("Deny"), findsOneWidget);
    });

    testWidgets("a directory grant offers no this-turn-only allow", (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1400, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await asking(
        tester,
        const ToolApproval(
          id: "call-2",
          toolName: "add_directory",
          argumentsText: "/home/yiannis/Projects/x",
          deniedDirs: ["/home/yiannis/Projects/x"],
        ),
      );

      expect(find.text("Allow"), findsNothing);
      expect(find.text("Always in chat"), findsOneWidget);
      expect(find.text("Always in project"), findsOneWidget);
      expect(find.text("Deny"), findsOneWidget);
    });

    testWidgets("leaving the sandbox offers them, asking about the command", (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1400, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await asking(
        tester,
        const ToolApproval(
          id: "call-1-reprompt",
          toolName: "bash",
          argumentsText: "podman ps",
          unsandboxed: true,
        ),
      );

      // Always writes a no-sandbox rule for these words.
      expect(find.text("Run without the sandbox?"), findsOneWidget);
      expect(find.text("podman ps"), findsOneWidget);
      expect(find.text("Always in chat"), findsOneWidget);
      expect(find.text("Always in project"), findsOneWidget);
      expect(find.text("Allow"), findsOneWidget);
    });
  });
}
