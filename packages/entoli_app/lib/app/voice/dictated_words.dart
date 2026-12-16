import "../completion.dart";
import "../composer.dart";
import "../embed_text.dart";
import "dictation.dart";

/// What is dictated into a field at its caret. The utterance still being said
/// stands there as a draft, replaced as more of it is heard.
class DictatedWords implements DictationPad {
  DictatedWords(this._field);

  final ComposerText _field;
  ({int start, String text})? _draft;

  /// Short enough for any service: some refuse a long one outright.
  static const _longest = 400;

  int get _caret => _field.caret ?? _field.text.length;

  @override
  String? get before {
    final end = _draft?.start ?? _caret;
    var start = 0;
    final text = _field.text;
    if (end > _longest) {
      start = end - _longest;
      // From a whole word on.
      while (start < end && !isCompletionSpace(text.codeUnitAt(start))) {
        start++;
      }
    }
    final written = EmbedText.without(text.substring(start, end)).trim();
    return written.isEmpty ? null : written;
  }

  @override
  void hearing(String words) => _write(words);

  @override
  void heard(String words) {
    _write(words);
    settle();
  }

  @override
  void settle() => _draft = null;

  /// Puts [words] in the draft's place. One the user has edited since is
  /// theirs, and is left alone.
  void _write(String words) {
    if (_draft == null && words.isEmpty) return;
    final text = _field.text;
    final caret = _caret;
    final (:start, text: drafted) = _draft ?? (start: caret, text: "");
    if (start > text.length || !text.startsWith(drafted, start)) return;
    final end = start + drafted.length;

    final rest = text.replaceRange(start, end, "");
    final written = words.isEmpty
        ? (text: rest, caret: start)
        : dictationInserted(rest, start, words);
    _field.edit(written.text, switch (caret) {
      _ when caret < start => caret,
      _ when caret > end => caret + written.caret - end,
      _ => written.caret,
    });
    _draft = (start: start, text: written.text.substring(start, written.caret));
  }
}
