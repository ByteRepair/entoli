import "l10n/translation.dart";
import "models.dart";
import "shell_job.dart" show firstLine;

/// What the user can react with; a reaction goes on the log as a user message
/// holding a [ReactionPart]. See "Reactions" in
/// `packages/entoli_core/lib/model/AGENTS.md`.
enum Reaction {
  thumbsUp("👍"),
  thumbsDown("👎"),
  fire("🔥"),
  angry("😠"),
  sad("😢"),
  thinking("🤔");

  const Reaction(this.emoji);

  final String emoji;

  /// The emoji in words, in the user's language and in English for the model.
  Phrase get label => Phrase(
    (tr) => switch (this) {
      thumbsUp => tr.model.thumbsUp,
      thumbsDown => tr.model.thumbsDown,
      fire => tr.model.fire,
      angry => tr.model.anger,
      sad => tr.model.sadness,
      thinking => tr.model.thoughtful,
    },
  );

  /// The reaction [emoji] is, or null for one this build does not offer.
  static Reaction? of(String emoji) =>
      values.where((r) => r.emoji == emoji).firstOrNull;
}

/// The user's [reaction] to [message] as the message that says it, carrying
/// [message]'s author.
Message reactionTo(
  Message message,
  Reaction reaction, {
  required String id,
  required DateTime at,
}) => Message(
  id: id,
  role: MessageRole.user,
  createdAt: at,
  parts: [
    MessagePart.reaction(
      messageId: message.id,
      emoji: reaction.emoji,
      author: message.author,
      // What tells the model which message it was: the id is never shown.
      excerpt: firstLine(message.plainText, max: 200),
    ),
  ],
);

extension Reactions on Message {
  /// The reaction this message is, or null; only a user message can be one.
  ReactionPart? get reaction => role == MessageRole.user
      ? parts.whereType<ReactionPart>().firstOrNull
      : null;

  /// Something the user said, rather than a reaction to what was.
  bool get isPrompt => role == MessageRole.user && reaction == null;
}

/// The reactions on [messages] not taken back, oldest first, matching [to] and
/// [emoji] where given.
Iterable<Message> liveReactions(
  List<Message> messages, {
  String? to,
  String? emoji,
}) => messages.where((m) {
  final reaction = m.reaction;
  return reaction != null &&
      m.retraction == null &&
      (to == null || reaction.messageId == to) &&
      (emoji == null || reaction.emoji == emoji);
});

/// The emoji each message on [messages] has live, by its id, each once in
/// first-made order.
Map<String, List<String>> reactionsOn(List<Message> messages) {
  final on = <String, List<String>>{};
  for (final message in liveReactions(messages)) {
    final reaction = message.reaction!;
    final emojis = on.putIfAbsent(reaction.messageId, () => []);
    if (!emojis.contains(reaction.emoji)) emojis.add(reaction.emoji);
  }
  return on;
}
