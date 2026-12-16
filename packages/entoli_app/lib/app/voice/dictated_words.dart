import "package:entoli_core/model/formatting.dart" show nonBlank, safeTail;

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

  static final _partWord = RegExp(r"^\S*\s+");

  int get _caret => _field.caret ?? _field.text.length;

  @override
  String? get context {
    final ahead = _field.text.substring(0, _draft?.start ?? _caret);
    final written = nonBlank(EmbedText.without(ahead));
    if (written == null || written.length <= _longest) return written;
    return safeTail(written, _longest).replaceFirst(_partWord, "");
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
        : wordsInserted(rest, start, words);
    final longer = written.caret - end;
    _field.edit(written.text, switch (caret) {
      _ when caret < start => caret,
      _ when caret > end => caret + longer,
      _ => written.caret,
    });
    _draft = words.isEmpty
        ? null
        : (start: start, text: written.text.substring(start, written.caret));
  }
}
