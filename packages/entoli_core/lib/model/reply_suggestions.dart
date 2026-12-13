import "dart:convert";

import "package:collection/collection.dart";

import "models.dart";

/// Below this many user messages the topic is too thin to guess the next one.
const _suggestAfterUserMessages = 5;

/// How much of the conversation the model is shown.
const _historyMessages = 10;

/// Per message: a reply can be a whole file, and every token is paid for.
const _messageLimit = 1500;

/// One short sentence, not an answer: two lines of a chip on a phone.
const maxSuggestionChars = 80;

/// Whether [thread] has gone on long enough to suggest replies under its end.
bool worthSuggesting(List<Message> thread) =>
    thread.lastOrNull?.role == MessageRole.assistant &&
    thread
            .where((m) => m.role == MessageRole.user)
            .take(_suggestAfterUserMessages)
            .length ==
        _suggestAfterUserMessages;

/// What the suggestion model is asked: the end of the conversation, and at
/// most [count] replies back as JSON.
String suggestionsPrompt(List<Message> thread, {required int count}) {
  final shown = [
    for (final m in thread.reversed)
      if (_said(m) case final text?) (role: m.role, text: text),
  ].take(_historyMessages).toList().reversed;
  final history = shown
      .map(
        (m) =>
            "${m.role == MessageRole.user ? "User" : "Assistant"}:\n${m.text}",
      )
      .join("\n\n");
  return """
Here is the end of a conversation between a user and an assistant. Suggest
replies the user is likely to send next.

Suggest at most $count. Only suggest a reply if the user would realistically
type it, or if it is a genuinely interesting follow-up. Fewer is better than
filler; none is fine. Write each one as the user would, in the user's language,
one short sentence of at most $maxSuggestionChars characters. Nothing the
assistant already did or offered to skip.

Answer with JSON alone, in this shape:

{"replies": ["...", "..."]}

The conversation:

$history""";
}

String? _said(Message m) {
  final text = switch (m.role) {
    MessageRole.user => m.plainText,
    MessageRole.assistant => m.finalText,
    _ => "",
  }.trim();
  if (text.isEmpty) return null;
  return text.length > _messageLimit
      ? "${text.substring(0, _messageLimit)}…"
      : text;
}

/// The replies as they can be shown, at most [count]. The model is asked for
/// JSON and often wraps it in a code fence or a sentence, so the object is
/// read out of whatever surrounds it; one that will not parse suggests
/// nothing.
List<String> cleanSuggestions(String raw, {required int count}) {
  final start = raw.indexOf(RegExp(r"[\[{]"));
  final end = raw.lastIndexOf(RegExp(r"[\]}]"));
  if (start < 0 || end < start) return const [];
  final Object? json;
  try {
    json = jsonDecode(raw.substring(start, end + 1));
  } on FormatException {
    return const [];
  }
  final list = switch (json) {
    {"replies": final List<dynamic> replies} => replies,
    final List<dynamic> replies => replies,
    _ => const [],
  };
  final seen = <String>{};
  return [
    for (final item in list)
      if (item is String)
        if (_clean(item) case final s?)
          if (seen.add(s.toLowerCase())) s,
  ].take(count).toList();
}

String? _clean(String reply) {
  final s = reply.replaceAll(RegExp(r"\s+"), " ").trim();
  // A tap sends it, and a `!` line runs on the user's machine unasked.
  if (s.startsWith("!")) return null;
  return s.isEmpty || s.length > maxSuggestionChars ? null : s;
}

/// Where a reply picked under [answerId] goes: null on the end of [thread],
/// where the answer is the last thing said to; otherwise the user message
/// said after it, which the reply stands beside as a new thread.
String? branchForReply(List<Message> thread, String answerId) {
  final at = thread.indexWhere((m) => m.id == answerId);
  if (at < 0) return null;
  return thread
      .skip(at + 1)
      .firstWhereOrNull((m) => m.role == MessageRole.user)
      ?.id;
}
