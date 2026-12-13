import "dart:convert";

import "package:collection/collection.dart";

import "agent_backend.dart";
import "formatting.dart" show safeCut;
import "app_settings.dart";
import "models.dart";
import "reaction.dart" show Reactions;
import "goal.dart" show GoalSet, goalCommandOf;
import "wired_skill.dart" show answeredByModel, wiredSkillFromText;

/// The replies suggested under one answer, kept on the log as a `callEvent`
/// keyed by the answer's id: an older build or peer keeps it unread, where a
/// record type of its own would stop their reader.
final class SuggestedReplies {
  SuggestedReplies(this.answerId, Iterable<String> replies)
    : replies = List.unmodifiable(replies);

  /// The `callEvent` kind they are logged as.
  static const eventKind = "suggestedReplies";

  /// One short sentence, not an answer: two lines of a chip on a phone.
  static const maxChars = 80;

  final String answerId;
  final List<String> replies;

  Map<String, dynamic> toJson() => {"replies": replies};

  /// The ones logged under [answerId] in [chat], or null.
  static SuggestedReplies? of(Chat chat, String answerId) {
    final data = chat.callEvents[answerId]?[eventKind];
    if (data == null) return null;
    // Read once per event: the bubble asks on every streamed token.
    return _read[data] ??= switch (data) {
      {"replies": final List<dynamic> replies} => SuggestedReplies(
        answerId,
        replies.whereType<String>(),
      ),
      _ => SuggestedReplies(answerId, const []),
    };
  }

  static final _read = Expando<SuggestedReplies>();

  /// Read out of the model's [answer], at most [count]: it is asked for JSON
  /// and often wraps it in a code fence or a sentence. Null where nothing
  /// usable is in it.
  static SuggestedReplies? parse(
    String answerId,
    String answer, {
    required int count,
  }) {
    final start = answer.indexOf("{");
    final end = answer.lastIndexOf("}");
    if (start < 0 || end < start) return null;
    final Object? json;
    try {
      json = jsonDecode(answer.substring(start, end + 1));
    } on FormatException {
      return null;
    }
    if (json case {"replies": final List<dynamic> said}) {
      final seen = <String>{};
      final replies = said
          .whereType<String>()
          .map(_shown)
          .nonNulls
          .where((r) => seen.add(r.toLowerCase()))
          .take(count)
          .toList();
      if (replies.isNotEmpty) return SuggestedReplies(answerId, replies);
    }
    return null;
  }

  /// [reply] on one line, or null where it cannot be offered: too long for
  /// a chip, or a `!` command, which a tap would run on the user's machine.
  static String? _shown(String reply) {
    final r = reply.replaceAll(RegExp(r"\s+"), " ").trim();
    if (r.isEmpty || r.length > maxChars || r.startsWith("!")) return null;
    return r;
  }

  /// Where [reply], picked from these, is said in [thread].
  PickedReply pick(String reply, List<Message> thread) {
    final at = thread.indexWhere((m) => m.id == answerId);
    final next = at < 0
        ? null
        : thread.skip(at + 1).firstWhereOrNull((m) => m.isPrompt);
    return next == null ? ReplyOnTheEnd(reply) : ReplyBeside(reply, next.id);
  }
}

/// A suggested reply the user picked, and where it goes.
sealed class PickedReply {
  const PickedReply(this.text);
  final String text;
}

/// Said next: nothing was said after the answer it was suggested under.
final class ReplyOnTheEnd extends PickedReply {
  const ReplyOnTheEnd(super.text);
}

/// A new thread beside [messageId], what the user said after the answer,
/// as an edit of that message is.
final class ReplyBeside extends PickedReply {
  const ReplyBeside(super.text, this.messageId);
  final String messageId;
}

/// Asks a light model what the user might say next under an answer, once
/// the chat has gone on long enough to guess from.
final class ReplySuggester {
  ReplySuggester._(this._backend, this._provider, this._model, this._count);

  /// Null where suggestions are off.
  static ReplySuggester? from(AppSettings settings, AgentBackend backend) {
    final provider = settings.suggestProviderId;
    if (provider == null) return null;
    return ReplySuggester._(
      backend,
      provider,
      settings.suggestModelId,
      settings.suggestCount,
    );
  }

  /// Below this many prompts the topic is too thin to guess the next one.
  static const _afterPrompts = 5;

  /// How much of the conversation the model is shown.
  static const _history = 10;

  /// Per message: a reply can be a whole file, and every token is paid for.
  static const _messageLimit = 1500;

  final AgentBackend _backend;
  final String _provider;
  final String? _model;
  final int _count;

  /// Whether [thread] ends in an answer worth suggesting under: a model's,
  /// to a prompt it answered, five prompts in.
  bool wants(List<Message> thread) {
    if (thread.lastOrNull?.role != MessageRole.assistant) return false;
    final prompts = thread.reversed.where((m) => m.isPrompt);
    return prompts.take(_afterPrompts).length == _afterPrompts &&
        answeredByModel(prompts.first.plainText);
  }

  /// Suggestions under [thread]'s last answer, or null where it is not
  /// [wants]ed or the model offered nothing usable.
  Future<SuggestedReplies?> suggest(List<Message> thread) async {
    if (!wants(thread)) return null;
    final answer = await _backend.ask(
      prompt(thread),
      model: _model,
      provider: _provider,
    );
    if (answer == null) return null;
    return SuggestedReplies.parse(thread.last.id, answer, count: _count);
  }

  /// What the model is asked: the end of [thread], and replies back as JSON.
  String prompt(List<Message> thread) {
    final shown = thread.reversed
        .map(_turnOf)
        .nonNulls
        .take(_history)
        .toList()
        .reversed;
    return """
Here is the end of a conversation between a user and an assistant. Suggest
replies the user is likely to send next.

Suggest at most $_count. Only suggest a reply if the user would realistically
type it, or if it is a genuinely interesting follow-up. Fewer is better than
filler; none is fine. Write each one as the user would, in the user's language,
one short sentence of at most ${SuggestedReplies.maxChars} characters. Nothing
the assistant already did or offered to skip.

Answer with JSON alone, in this shape:

{"replies": ["...", "..."]}

The conversation:

${shown.join("\n\n")}""";
  }

  /// [m] as the prompt shows it, or null where it said nothing to show.
  static String? _turnOf(Message m) {
    final (who, text) = switch (m.role) {
      MessageRole.user when m.isPrompt => ("User", _userSaid(m.plainText)),
      MessageRole.assistant => ("Assistant", m.finalText),
      _ => ("", ""),
    };
    final said = text?.trim() ?? "";
    if (said.isEmpty) return null;
    final cut = said.length > _messageLimit
        ? "${safeCut(said, _messageLimit)}…"
        : said;
    return "$who:\n$cut";
  }

  /// [text] as the model is shown it: a goal's objective rather than the
  /// command, and nothing of a command no model answered.
  static String? _userSaid(String text) {
    if (!answeredByModel(text)) return null;
    return switch (wiredSkillFromText(text)) {
      null => text,
      final wired => switch (goalCommandOf(wired.arguments)) {
        GoalSet(:final objective) => objective,
        _ => null,
      },
    };
  }
}
