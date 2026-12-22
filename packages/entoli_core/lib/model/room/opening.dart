import "../chat_log.dart";
import "../models.dart";
import "../todo_reminder.dart";
import "../wired_skill.dart";
import "roster.dart";

/// A turn about to open, worked out from the conversation: who answers, what
/// they are handed, and what is written down to start it. The empty reply is
/// written down first, so a chat killed before the model says anything still
/// shows what was asked.
final class Opening {
  Opening._({
    required this.answerer,
    required this.say,
    required this.reply,
    required this.history,
    required this.chat,
    required this.records,
  });

  final String answerer;

  /// The prompt as the participant is handed it, its routing stamped.
  final Message say;

  /// The reply the turn writes, empty.
  final Message reply;

  /// What the participant has heard: the conversation before [say].
  final List<Message> history;

  final Chat chat;

  /// What the log gains.
  final List<ChatRecord> records;

  /// The opening of a turn on [prompt] in [chat], or null for an edit whose
  /// message has gone. [prompt] may be new or already on the log; [replacing]
  /// is the message the turn is an alternative to, and [member] is who the
  /// room's schedule decided answers.
  static Opening? of(
    Chat chat,
    Message prompt, {
    required Roster roster,
    required String Function() newId,
    Message? replacing,
    String? member,
  }) {
    // By id: a mention list's later member brings the prompt as it was
    // before the first one's turn stamped and logged it.
    final loggedAt = chat.messages.indexWhere((m) => m.id == prompt.id);
    final logged = loggedAt >= 0;
    final at = logged
        ? loggedAt
        : replacing == null
        ? chat.messages.length
        : chat.messages.indexWhere((m) => m.id == replacing.id);
    if (at < 0) return null;
    final answerer = member ?? roster.answering(prompt);

    // The task-list note only ahead of a prompt new to the log: before a logged
    // one it would rewrite what the model has read.
    final reminder =
        replacing == null &&
            !logged &&
            prompt.role == MessageRole.user &&
            answeredByModel(prompt.plainText)
        ? TodoReminder.due(
            chat.messages,
            viewer: answerer,
          )?.message(id: newId(), to: answerer)
        : null;

    // The routing record is stamped once here for a say new to the log; one
    // already on the log keeps the record it landed with.
    final say = logged
        ? chat.messages[loggedAt]
        : prompt.copyWith(
            omadaOn: roster.omada,
            addressees: roster.addressees(prompt),
          );
    final reply = Message(
      id: newId(),
      // The role is the render class, not the author: `author` names them.
      role: MessageRole.assistant,
      createdAt: DateTime.now(),
      parts: const [],
      author: "${CompletionKind.agent.trigger}$answerer",
    );
    // The room's mode rides the turn's opener: the page draws a separator
    // above an opener whose mode flips from the last one.
    final written = logged
        ? [reply.copyWith(omadaOn: roster.omada)]
        : [?reminder, say, reply];
    return Opening._(
      answerer: answerer,
      say: say,
      reply: reply,
      history: [...chat.messages.take(at), ?reminder],
      chat: chat
          .withTurn(written, replacing: replacing)
          .copyWith(state: chat.state.copyWith(updatedAt: DateTime.now())),
      records: recordsOf(
        written,
        siblingOf: replacing?.id,
        replacing: replacing != null && !chat.worthAThread(replacing),
      ),
    );
  }
}
