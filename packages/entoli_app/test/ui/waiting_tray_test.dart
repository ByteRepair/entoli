import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:entoli_app/ui/chat/widgets/waiting_tray.dart";
import "package:entoli_core/model/models.dart";

import "../fakes.dart";

void main() {
  final steer = userMessage("use the other file");
  final queued = userMessage("run the code-review skill");

  Future<List<String>> pump(
    WidgetTester tester, {
    List<Message> steering = const [],
    List<Message> waiting = const [],
    bool steerable = true,
    bool canSendNow = true,
    bool canEdit = true,
  }) async {
    final asked = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WaitingTray(
            steering: steering,
            queued: waiting,
            onQueue: (id) => asked.add("queue $id"),
            onSteer: (id) => asked.add("steer $id"),
            onSteerNow: (id) => asked.add("sendNow $id"),
            canSteer: (say) => steerable,
            canSteerNow: (say) => canSendNow,
            canEdit: canEdit,
            onWithdraw: (id) => asked.add("withdraw $id"),
            onRemove: (id) => asked.add("remove $id"),
          ),
        ),
      ),
    );
    return asked;
  }

  testWidgets("draws nothing while nothing waits", (tester) async {
    await pump(tester);
    expect(find.byType(Text), findsNothing);
  });

  testWidgets("a steer is read now, moved after the turn, or taken back or "
      "removed", (tester) async {
    final asked = await pump(tester, steering: [steer]);
    expect(find.text("At the next step"), findsOneWidget);
    expect(find.text("After this turn"), findsNothing);
    await tester.tap(find.byTooltip("Send now"));
    await tester.tap(find.byTooltip("Send after this turn instead"));
    await tester.tap(find.byTooltip("Take back"));
    await tester.tap(find.byTooltip("Remove"));
    expect(asked, [
      "sendNow ${steer.id}",
      "queue ${steer.id}",
      "withdraw ${steer.id}",
      "remove ${steer.id}",
    ]);
  });

  testWidgets("a queued say is sent at the next step, or taken back or "
      "removed", (tester) async {
    final asked = await pump(tester, steering: [steer], waiting: [queued]);
    expect(find.text("After this turn"), findsOneWidget);
    await tester.tap(find.byTooltip("Send at the next step"));
    await tester.tap(find.byTooltip("Take back").last);
    await tester.tap(find.byTooltip("Remove").last);
    expect(asked, [
      "steer ${queued.id}",
      "withdraw ${queued.id}",
      "remove ${queued.id}",
    ]);
  });

  testWidgets("its header folds the whole of it away and back", (tester) async {
    await pump(tester, steering: [steer], waiting: [queued]);
    expect(find.text("Waiting to send"), findsOneWidget);
    expect(find.text("use the other file"), findsOneWidget);

    await tester.tap(find.byIcon(Icons.expand_more));
    await tester.pump();
    expect(find.text("use the other file"), findsOneWidget);

    await tester.pumpAndSettle();
    expect(find.text("use the other file"), findsNothing);
    expect(find.text("run the code-review skill"), findsNothing);

    await tester.tap(find.byIcon(Icons.expand_more));
    await tester.pumpAndSettle();
    expect(find.text("run the code-review skill"), findsOneWidget);
  });

  testWidgets("a queued say no running turn would read is not offered at the "
      "next step", (tester) async {
    await pump(tester, waiting: [queued], steerable: false);
    expect(find.byTooltip("Send at the next step"), findsNothing);
    expect(find.byTooltip("Take back"), findsOneWidget);
  });

  testWidgets("a steer is not read now while the turn waits on the user", (
    tester,
  ) async {
    await pump(tester, steering: [steer], canSendNow: false);
    expect(find.byTooltip("Send now"), findsNothing);
    expect(find.byTooltip("Send after this turn instead"), findsOneWidget);
  });

  testWidgets("a mirror's tray offers only Send now on a steered say", (
    tester,
  ) async {
    final asked = await pump(
      tester,
      steering: [steer],
      waiting: [queued],
      canEdit: false,
    );
    expect(find.byTooltip("Send now"), findsOneWidget);
    expect(find.byTooltip("Send after this turn instead"), findsNothing);
    expect(find.byTooltip("Take back"), findsNothing);
    expect(find.byTooltip("Remove"), findsNothing);
    await tester.tap(find.byTooltip("Send now"));
    expect(asked, ["sendNow ${steer.id}"]);
  });
}
