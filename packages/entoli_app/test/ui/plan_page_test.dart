import "dart:io";

import "package:entoli_app/app/chat_controller.dart";
import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;
import "package:entoli_core/model/agent_backend.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/plan.dart";
import "package:entoli_core/view/chat/plan_page.dart";
import "package:entoli_core/view/widgets/drawer_route.dart";

import "../harness.dart";

void main() {
  late TestApp app;

  setUp(() => app = TestApp.create());
  tearDown(() => app.dispose());

  Future<String> chatWithPlan(WidgetTester tester, String? plan) =>
      io(tester, () async {
        final chat = await app.seedChat();
        if (plan != null) {
          final workspace = app.config.workspaceDir(chat.state.id);
          await Directory(workspace).create(recursive: true);
          await File(p.join(workspace, planFileName)).writeAsString(plan);
        }
        return chat.state.id;
      });

  testWidgets("how far it has got, and each task opening to its plan", (
    tester,
  ) async {
    final id = await chatWithPlan(
      tester,
      "# Plan\n\n## Tasks\n\n- [x] read the parser\n"
      "  Start at `parse.dart`.\n- [ ] fix the header\n",
    );
    await app.pump(tester, PlanPage(chatId: id));
    await pumpUntil(tester, find.text("1 of 2 tasks done"));

    final bar = tester.widget<LinearProgressIndicator>(
      find.byType(LinearProgressIndicator),
    );
    expect(bar.value, 0.5);
    // One section is no reason for a heading.
    expect(find.text("Tasks"), findsNothing);
    expect(find.byTooltip("Done"), findsOneWidget);
    expect(find.byTooltip("To do"), findsOneWidget);

    expect(find.textContaining("parse.dart"), findsNothing);
    await tester.tap(find.text("1. read the parser"));
    await settleIo(tester);
    expect(find.textContaining("parse.dart"), findsOneWidget);
  });

  testWidgets("several sections each have their heading", (tester) async {
    final id = await chatWithPlan(
      tester,
      "# Plan\n\n## Read\n\n- [x] read the parser\n\n"
      "## Fix\n\n- [ ] fix the header\n",
    );
    await app.pump(tester, PlanPage(chatId: id));
    await pumpUntil(tester, find.text("Read"));

    expect(find.text("Read"), findsOneWidget);
    expect(find.text("Fix"), findsOneWidget);
  });

  testWidgets("a chat with no plan says so", (tester) async {
    final id = await chatWithPlan(tester, null);
    await app.pump(tester, PlanPage(chatId: id));
    await pumpUntil(tester, find.text("This chat has no plan."));
    expect(find.byType(LinearProgressIndicator), findsNothing);
  });

  testWidgets("it opens as a drawer over the chat, a page when narrow", (
    tester,
  ) async {
    final id = await chatWithPlan(
      tester,
      "# Plan\n\n## Tasks\n\n- [ ] a task\n",
    );
    useWindow(tester, const Size(800, 800));
    await app.pump(
      tester,
      Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => openPlan(context, id),
            child: const Text("host"),
          ),
        ),
      ),
    );
    await tester.tap(find.text("host"));
    await pumpUntil(tester, find.text("0 of 1 tasks done"));

    final page = tester.element(find.byType(PlanPage));
    expect(ModalRoute.of(page), isA<DrawerRoute<void>>());
    expect(InDrawer.of(page), isTrue);

    // Narrower than compactWidth: the theme's page, no longer a drawer.
    useWindow(tester, const Size(400, 800));
    await tester.pumpAndSettle();
    expect(InDrawer.of(tester.element(find.byType(PlanPage))), isFalse);
    expect(find.byType(PlanPage), findsOneWidget);
  });

  testWidgets("a plan record redraws the page where the plan stands", (
    tester,
  ) async {
    final id = await chatWithPlan(tester, "# Plan\n\n## Tasks\n\n- [ ] one\n");
    await app.pump(tester, PlanPage(chatId: id));
    await pumpUntil(tester, find.text("0 of 1 tasks done"));

    // No tool result: a record alone moves the plan, and the page follows.
    final controller = app.container.read(chatControllerProvider(id).notifier);
    await io(tester, () async {
      app.backend.scriptedEvents = [
        const PlanEvent(PlanChange.activated, title: "Ship it"),
        const DoneEvent(),
      ];
      await controller.send("present it");
    });
    // A file change no tool result names, then a record alone: the provider
    // follows the record, so both the state and the file refresh.
    await io(tester, () async {
      await File(
        p.join(app.config.workspaceDir(id), planFileName),
      ).writeAsString("# Plan\n\n## Tasks\n\n- [x] one\n");
    });
    await io(tester, () => controller.send("/plan pause"));
    await settleIo(tester);
    await pumpUntil(tester, find.text("Plan paused"));
    expect(find.text("1 of 1 tasks done"), findsOneWidget);
  });
}
