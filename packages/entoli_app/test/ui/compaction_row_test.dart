import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/l10n/translation.dart"
    show Verbatim, englishWords;
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/room/room_state.dart"
    show CompactionFailed, CompactionRefused;
import "package:entoli_core/transcript/activity.dart" show TranscriptHandOff;
import "package:entoli_core/transcript/transcript.dart";
import "package:entoli_core/view/chat/activity/card.dart" show ActivityCard;
import "package:entoli_core/view/chat/widgets/message_text.dart"
    show MarkdownMessageText;
import "package:entoli_core/view/chat/widgets/retry_button.dart";

import "../harness.dart" show makeState, pumpTranscriptRow;

/// Records the compaction retry the row's Retry button asks for.
class _RecordingHandOff implements TranscriptHandOff {
  final retried = <String>[];

  @override
  Future<void> retryCompaction(String chatId) async => retried.add(chatId);

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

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
      compactFailure: const CompactionFailed(Verbatim(reason)),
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
      compactFailure: const CompactionFailed(Verbatim(reason)),
      running: true,
    ).rows;
    await pumpTranscriptRow(tester, entries.last);

    expect(find.text(reason), findsOneWidget);
    expect(find.byType(RetryButton), findsNothing);
  });

  testWidgets("a refused /compact offers nothing to retry", (tester) async {
    const reason = "Wait for the turn to finish before compacting";
    final entries = Transcript.of(
      "c1",
      Chat(state: makeState("c1")),
      compactFailure: const CompactionRefused(Verbatim(reason)),
    ).rows;
    await pumpTranscriptRow(tester, entries.last);

    expect(find.text(reason), findsOneWidget);
    expect(find.byType(RetryButton), findsNothing);
  });
}
