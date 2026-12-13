/// What the title model is shown of each side: a reply can be a whole file,
/// and the light model is charged for every token of it.
const _promptLimit = 3000;

const maxSuggestions = 3;

/// A chip, not a message: one that runs longer is the model writing an answer.
const _maxChars = 80;

/// What the title model is asked once a turn is over: what the user might say
/// next, in their voice, one per line.
String suggestionsPrompt({required String said, required String reply}) =>
    """
Here is the end of a conversation between a user and an assistant. Suggest up
to $maxSuggestions short replies the user might send next.

Write each as the user would type it, in the user's language, under 8 words.
Make them different from each other: a follow-up question, a next step, a
request to change something. Nothing the assistant already did.

Reply with one suggestion per line and nothing else: no numbering, no quotes,
no explanation.

The user said:

${_cut(said)}

The assistant replied:

${_cut(reply)}""";

String _cut(String text) => text.length > _promptLimit
    ? "…${text.substring(text.length - _promptLimit)}"
    : text;

/// The suggestions as they can be shown. Every rule here is one of the
/// instructions above being ignored, which light models do.
List<String> cleanSuggestions(String raw) {
  final seen = <String>{};
  return [
    for (final line in raw.split("\n"))
      if (_clean(line) case final s?)
        if (seen.add(s.toLowerCase())) s,
  ].take(maxSuggestions).toList();
}

String? _clean(String line) {
  final s = line
      .trim()
      // A list marker, numbered or not, then the quotes around it.
      .replaceFirst(RegExp(r"""^(?:[-*•]|\d+[.)])\s*"""), "")
      .replaceFirst(RegExp(r"""^["“'*]+"""), "")
      .replaceFirst(RegExp(r"""["”'*]+$"""), "")
      .replaceAll(RegExp(r"\s+"), " ")
      .trim();
  if (s.isEmpty || s.length > _maxChars) return null;
  // A preamble ("Here are some suggestions:") is not one.
  if (s.endsWith(":")) return null;
  return s;
}
