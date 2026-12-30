import "dart:convert";

/// What a session's push or finish answers, of what is used: final words,
/// whether words are still open, and the end-of-turn head. The paragraphing
/// `replace` is dropped.
sealed class TinyAsrEvent {
  const TinyAsrEvent();

  /// The JSON array a push answers.
  static List<TinyAsrEvent> parse(String json) => [
    for (final event in jsonDecode(json) as List<dynamic>)
      ?_event(event as Map<String, dynamic>),
  ];

  static TinyAsrEvent? _event(Map<String, dynamic> json) =>
      switch (json["type"]) {
        "commit" => TinyAsrCommit([
          for (final word in json["words"] as List<dynamic>)
            TinyAsrWord.fromJson(word as Map<String, dynamic>),
        ]),
        "partial" => TinyAsrPartial(
          (json["open"] as List<dynamic>? ?? const []).isNotEmpty ||
              (json["tail"] as List<dynamic>? ?? const []).isNotEmpty,
        ),
        "eou" => TinyAsrEndOfTurn((json["p"] as num).toDouble()),
        _ => null,
      };
}

/// Words that will not change, to be appended to what came before.
class TinyAsrCommit extends TinyAsrEvent {
  const TinyAsrCommit(this.words);
  final List<TinyAsrWord> words;
}

/// Words not final yet; only whether there are any is read, since the dock
/// draws committed words alone.
class TinyAsrPartial extends TinyAsrEvent {
  const TinyAsrPartial(this.speaking);
  final bool speaking;
}

/// A pause, and how likely it is the speaker has finished.
class TinyAsrEndOfTurn extends TinyAsrEvent {
  const TinyAsrEndOfTurn(this.p);
  final double p;

  /// The library's own threshold: above it the sentence ends.
  bool get ends => p > 0.5;
}

class TinyAsrWord {
  const TinyAsrWord(this.text, {this.join = false});

  TinyAsrWord.fromJson(Map<String, dynamic> json)
    : text = json["text"] as String,
      join = json["join"] == true;

  final String text;

  /// Written without a space before it: punctuation, or a script with none.
  final bool join;

  static String joinAll(Iterable<TinyAsrWord> words) {
    final out = StringBuffer();
    for (final word in words) {
      if (out.isNotEmpty && !word.join) out.write(" ");
      out.write(word.text);
    }
    return out.toString();
  }
}

/// Committed words gathered until a pause the head says ends the sentence, or
/// [silence] seconds of audio with no word new or open where the head
/// misjudged one:
/// one utterance per turn, as the VAD gives sherpa.
class TinyAsrTurns {
  TinyAsrTurns({this.silence = 2.0});

  final double silence;

  final _words = <TinyAsrWord>[];
  var _quiet = 0.0;

  /// The turns [events] end, in order; [seconds] is the audio they answered.
  List<String> add(List<TinyAsrEvent> events, {double seconds = 0}) {
    final turns = <String>[];
    for (final event in events) {
      switch (event) {
        case TinyAsrCommit(:final words):
          _words.addAll(words);
          if (words.isNotEmpty) _quiet = 0;
        case TinyAsrPartial(speaking: true):
          _quiet = 0;
        case TinyAsrEndOfTurn(ends: true):
          if (rest() case final turn?) turns.add(turn);
        case TinyAsrEndOfTurn() || TinyAsrPartial():
      }
    }
    _quiet += seconds;
    if (_quiet >= silence) {
      if (rest() case final turn?) turns.add(turn);
    }
    return turns;
  }

  /// What is gathered, as a turn, or null where nothing is.
  String? rest() {
    final text = TinyAsrWord.joinAll(_words).trim();
    _words.clear();
    _quiet = 0;
    return text.isEmpty ? null : text;
  }
}
