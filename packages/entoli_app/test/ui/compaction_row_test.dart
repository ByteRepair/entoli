import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/l10n/translation.dart"
    show Verbatim, englishWords;
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/room/room_state.dart"
    show ChatViewState, CompactionFailed, CompactionRefused;
import "package:entoli_core/transcript/activity.dart" show TranscriptHandOff;
import "package:entoli_core/transcript/message.dart"
    show CompactionInsert, MessageInsert;
import "package:entoli_core/transcript/transcript.dart";
import "package:entoli_core/view/chat/activity/card.dart" show ActivityCard;
import "package:entoli_core/view/chat/widgets/compaction_divider.dart"
    show CompactionDivider;
import "package:entoli_core/view/chat/widgets/message_bubble.dart";
import "package:entoli_core/view/chat/widgets/message_text.dart"
    show MarkdownMessageText;
import "package:entoli_core/view/chat/widgets/retry_button.dart";
import "package:entoli_core/view/transcript_bindings.dart"
    show transcriptOverrides;

import "../harness.dart" show makeState, pumpTranscriptRow;

/// Records the compaction retry the row's Retry button asks for.
class _RecordingHandOff implements TranscriptHandOff {
  final retried = <String>[];

  @override
  Future<void> retryCompaction(String chatId) async => retried.add(chatId);

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

/// The reply [message] in a bubble, [inserts] where something is drawn inside
/// it.
Future<void> showBubble(
  WidgetTester tester,
  Message message, {
  List<MessageInsert> inserts = const [],
}) => tester.pumpWidget(
  ProviderScope(
    overrides: transcriptOverrides,
    child: MaterialApp(
      home: Scaffold(
        body: MessageBubble(chatId: "c1", message: message, inserts: inserts),
      ),
    ),
  ),
);

/// How far down the bubble the text holding [text] sits.
double dy(WidgetTester tester, String text) =>
    tester.getTopLeft(find.textContaining(text, findRichText: true)).dy;

/// How far down the bubble its compaction divider sits.
double dividerAt(WidgetTester tester) =>
    tester.getTopLeft(find.text(CompactionRow.text.english)).dy;

void main() {
  testWidgets("the divider keeps the summary behind it, in the drawer", (
    tester,
  ) async {
    const summary = "The **handover** so far.";
    await pumpTranscriptRow(tester, const CompactionRow(summary, after: "m1"));

    expect(find.text(CompactionRow.text.english), findsOneWidget);
    expect(find.textContaining("handover", findRichText: true), findsNothing);

    await tester.tap(find.text(CompactionRow.text.english));
    await tester.pumpAndSettle();

    expect(find.byType(ActivityCard), findsOneWidget);
    expect(find.byType(MarkdownMessageText), findsOneWidget);
    expect(find.textContaining("handover", findRichText: true), findsOneWidget);
  });

  testWidgets("a failed compaction says why, and Retry compacts again", (
    tester,
  ) async {
    const reason = "The summarizer gave back an empty summary.";
    final entries = Transcript.of(
      "c1",
      Chat(state: makeState("c1")),
      view: ChatViewState(
        compactFailure: const CompactionFailed(Verbatim(reason)),
      ),
    ).rows;
    final handOff = _RecordingHandOff();
    await pumpTranscriptRow(tester, entries.last, handOff: handOff);

    expect(find.text(CompactionFailedRow.text.english), findsOneWidget);
    expect(find.text(reason), findsOneWidget);
    await tester.tap(find.text(englishWords.common.retry));
    expect(handOff.retried, ["c1"]);
  });

  testWidgets("a failure while a turn runs offers nothing to retry yet", (
    tester,
  ) async {
    const reason = "The summarizer gave back an empty summary.";
    final entries = Transcript.of(
      "c1",
      Chat(state: makeState("c1")),
      view: ChatViewState(
        compactFailure: const CompactionFailed(Verbatim(reason)),
        isRunning: true,
      ),
    ).rows;
    await pumpTranscriptRow(tester, entries.last);

    expect(find.text(reason), findsOneWidget);
    expect(find.byType(RetryButton), findsNothing);
  });

  testWidgets("a reply that was cut in the middle draws the divider where "
      "the cut fell", (tester) async {
    const summary = "The **handover** so far.";
    final message = Message(
      id: "m1",
      role: MessageRole.assistant,
      createdAt: DateTime(2026),
      parts: const [
        TextPart(text: "First part."),
        TextPart(text: "Second part."),
      ],
    );
    await showBubble(
      tester,
      message,
      inserts: const [CompactionInsert(summary: summary, after: 1)],
    );

    expect(dy(tester, "First part."), lessThan(dividerAt(tester)));
    expect(dividerAt(tester), lessThan(dy(tester, "Second part.")));
    expect(
      tester.widget<CompactionDivider>(find.byType(CompactionDivider)).summary,
      summary,
    );
    expect(find.textContaining("handover", findRichText: true), findsNothing);
  });

  testWidgets("a cut the reply has not written past is held at its end, and "
      "the next part lands below it", (tester) async {
    Message reply(List<String> parts) => Message(
      id: "m1",
      role: MessageRole.assistant,
      createdAt: DateTime(2026),
      parts: [for (final text in parts) TextPart(text: text)],
    );
    Future<void> show(Message message) => showBubble(
      tester,
      message,
      inserts: const [
        CompactionInsert(summary: "The handover so far.", after: 2),
      ],
    );

    await show(reply(["First part.", "Second part."]));
    expect(dy(tester, "Second part."), lessThan(dividerAt(tester)));

    await show(reply(["First part.", "Second part.", "Third part."]));
    expect(dy(tester, "Second part."), lessThan(dividerAt(tester)));
    expect(dividerAt(tester), lessThan(dy(tester, "Third part.")));
  });

  testWidgets("a refused /compact offers nothing to retry", (tester) async {
    const reason = "Wait for the turn to finish before compacting";
    final entries = Transcript.of(
      "c1",
      Chat(state: makeState("c1")),
      view: ChatViewState(
        compactFailure: const CompactionRefused(Verbatim(reason)),
      ),
    ).rows;
    await pumpTranscriptRow(tester, entries.last);

    expect(find.text(reason), findsOneWidget);
    expect(find.byType(RetryButton), findsNothing);
  });
}
