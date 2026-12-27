import "dart:async";

import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/agent_backend.dart";
import "package:entoli_core/model/l10n/translation.dart" show englishWords;
import "package:entoli_core/transcript/transcript.dart"
    show CompactionFailedRow, CompactionRow;
import "package:entoli_app/app/chat_controller.dart";
import "package:entoli_app/ui/chat/chat_page.dart";
import "package:entoli_app/ui/chat/widgets/composer.dart";
import "package:entoli_app/ui/selection.dart";

import "../fakes.dart" show FakeBackend;
import "../harness.dart";

/// The row the spinner is on: what the turn last said about itself is shown
/// beside it, and trouble wins the row.
void main() {
  late TestApp app;

  setUp(() => app = TestApp.create());
  tearDown(() => app.dispose());

  /// A turn parked mid-flight after [events], over a list the way `heldTurn`
  /// does one event, since what this file is about is one event replacing
  /// another. Pumps until [until], the last event's row; the spinner is up as
  /// soon as the turn starts, before the events reach the screen.
  Future<void> waitingAfter(
    WidgetTester tester,
    List<AgentEvent> events, {
    required Finder until,
  }) async {
    app.backend.scriptedEvents = events;
    app.backend.hold = Completer<void>();
    addTearDown(() => app.backend.hold?.complete());

    final chat = await io(tester, () => app.repo.createChat());
    final id = chat.state.id;
    app.container.read(selectedChatIdProvider.notifier).select(id);
    await app.pump(tester, const ChatPage(), settle: false);
    await pumpUntil(tester, find.byType(Composer));
    await io(
      tester,
      () => app.container.read(chatControllerProvider(id).notifier).send("go"),
    );
    await pumpUntil(tester, until);
  }

  testWidgets("what the turn is doing is drawn beside the spinner", (
    tester,
  ) async {
    final status = find.text("Reading the prompt · 43%");
    await waitingAfter(tester, const [
      StatusEvent("Reading the prompt · 43%"),
    ], until: status);

    expect(status, findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsWidgets);
  });

  testWidgets("the latest replaces the last, since it is one row", (
    tester,
  ) async {
    final latest = find.text("Reading the prompt · 80%");
    await waitingAfter(tester, const [
      StatusEvent("Thinking"),
      StatusEvent("Reading the prompt · 80%"),
    ], until: latest);

    expect(latest, findsOneWidget);
    expect(find.text("Thinking"), findsNothing);
  });

  testWidgets("trouble takes the row over from the status", (tester) async {
    final trouble = find.textContaining("rate limited");
    await waitingAfter(tester, const [
      StatusEvent("Thinking"),
      RetryEvent(attempt: 2, message: "you have been rate limited"),
    ], until: trouble);

    // "Thinking" beside a retry would claim the turn is fine; the reader needs
    // the news.
    expect(trouble, findsOneWidget);
    expect(find.text("Thinking"), findsNothing);
  });

  testWidgets("a refused /compact is said though the reply already has text", (
    tester,
  ) async {
    final id = await heldTurn(
      tester,
      app,
      event: const TextDelta("Part of the reply."),
      until: find.textContaining("Part of the reply."),
    );
    final controller = app.container.read(chatControllerProvider(id).notifier);
    unawaited(controller.send("/compact"));

    final reason = find.text(englishWords.transcript.waitBeforeCompacting);
    await pumpUntil(tester, reason);

    expect(reason, findsOneWidget);
    expect(find.text(CompactionFailedRow.text.english), findsOneWidget);
  });

  testWidgets("a failed automatic compaction offers Retry, which compacts", (
    tester,
  ) async {
    final chat = await io(tester, () => app.repo.createChat());
    final id = chat.state.id;
    // Past 80% of the 400k default ceiling.
    app.backend.usageHolder[id] = 330000;
    // scriptedSummary null: the summarizer said nothing.
    app.container.read(selectedChatIdProvider.notifier).select(id);
    await app.pump(tester, const ChatPage(), settle: false);
    await pumpUntil(tester, find.byType(Composer));
    await io(
      tester,
      () =>
          app.container.read(chatControllerProvider(id).notifier).send("grow"),
    );

    final reason = find.text(FakeBackend.compactFailure);
    await pumpUntil(tester, reason);
    expect(find.text(CompactionFailedRow.text.english), findsOneWidget);

    app.backend.scriptedSummary = "The user said hello.";
    await tester.tap(find.text(englishWords.common.retry));
    await pumpUntil(tester, find.text(CompactionRow.text.english));

    expect(find.text(CompactionFailedRow.text.english), findsNothing);
    expect(
      (await io(tester, () => app.repo.openChat(id))).compactions,
      hasLength(1),
    );
  });
}
