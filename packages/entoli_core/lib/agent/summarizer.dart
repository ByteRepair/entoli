import "../model/log.dart" show logFailure;
import "compact_prompt.dart";
import "llm/llm_client.dart";
import "templates.dart" show summaryTurn;

/// What a summary came back as: the summary text, or a sentence saying why
/// there is none — the summarizer's own failure, worded for the user.
sealed class SummaryOutcome {
  const SummaryOutcome();
}

final class Summarized extends SummaryOutcome {
  const Summarized(this.text);
  final String text;
}

final class SummaryFailed extends SummaryOutcome {
  const SummaryFailed(this.reason);
  final String reason;
}

/// Who summarizes a conversation as the model reads it, for the agent's own
/// compaction of a running turn: the backend's summarizer, bound where both it
/// and the chat's model are. Null leaves a turn to send what it holds.
typedef Summarize =
    Future<SummaryOutcome> Function(
      List<LlmMessage> conversation, {
      required bool folds,
    });

/// One summary of [conversation] — the conversation as any turn would read it,
/// one ask, one reply, in pieces when it does not fit one — shared by
/// `/compact` and by the auto-compaction inside a running turn, so a summary is
/// worded the same either way. What does not fit one ask is read in pieces, in
/// order, each folded into the summary so far, so the marker covers everything
/// it names. A piece the summarizer errors on or answers empty is asked once
/// more as the same piece. See "Compaction in detail" in `compaction.md`.
final class ConversationSummarizer {
  ConversationSummarizer({
    required this.complete,
    required this.window,
    required this.chatId,
  });

  /// One ask, answered or null for an empty answer.
  final Future<String?> Function(
    List<LlmMessage> messages, {
    required Duration timeout,
  })
  complete;

  /// The model's window: what the summarizer reads at once is half of it,
  /// leaving room for the summary it writes.
  final int window;

  /// Which chat, for the log.
  final String chatId;

  int get budget => window ~/ 2;

  Future<SummaryOutcome> summarize(
    List<LlmMessage> conversation, {
    String? instructions,
    bool folds = false,
  }) async {
    if (conversation.isEmpty) {
      return const SummaryFailed("There is nothing to summarize yet.");
    }
    final pieces = SummaryPieces(conversation);
    String? summary;
    for (var part = 1; !pieces.isDone; part++) {
      final room =
          budget -
          estimateTokens(
            CompactPrompt.build(
              conversation: const [],
              instructions: instructions,
              folds: folds,
            ),
          );
      // The first piece opens with the marker's summary turn where one applies,
      // as the projection words it; each later one with the summary so far,
      // worded the same.
      final piece = pieces.next(
        room,
        lead: summary == null ? null : summaryTurn(summary),
      );
      final which = part == 1 && pieces.isDone ? "" : "Part $part: ";
      if (piece == null) {
        return SummaryFailed(
          "${which}a step of this conversation could not be cut to fit the "
          "${tokens(budget)} tokens the summarizer can read at once.",
        );
      }
      final cut = CompactPrompt.build(
        conversation: piece,
        instructions: instructions,
        folds: folds,
      );
      String? folded;
      var failure = "";
      // One retry of the same piece: an error or an empty reply is the
      // summarizer's, not the piece's.
      for (var attempt = 0; attempt < 2 && folded == null; attempt++) {
        try {
          final reply = await complete(
            cut,
            timeout: const Duration(minutes: 3),
          );
          folded = reply == null ? null : CompactPrompt.summaryFrom(reply);
          if (folded == null) {
            failure = "The summarizer gave back an empty summary.";
          }
        } catch (e) {
          logFailure("compact", "summarizer failed for $chatId", e);
          failure = "The summarizer failed: ${"$e".split("\n").first}";
        }
      }
      if (folded == null) return SummaryFailed("$which$failure");
      summary = folded;
      folds = true;
    }
    return Summarized(summary!);
  }

  /// A token count as the failure says it: "750k", not "749148".
  static String tokens(int n) => n >= 1000 ? "${(n / 1000).round()}k" : "$n";
}
