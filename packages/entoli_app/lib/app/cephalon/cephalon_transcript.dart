import "package:entoli_core/model/models.dart";

/// What the user asked Cephalon, and what the driver said and did since: one
/// exchange in the chat once both sides are there.
class CephalonTranscript {
  final _asked = <String>[];
  final _answer = <String>[];
  final _acted = <String>[];

  /// The user's words for the exchange being built.
  void asked(String words) => _asked.add(words);

  /// Those words, empty where they have landed.
  String get asking => _asked.join("\n");

  /// Something the driver said.
  void answered(String text) => _answer.add(text);

  /// A command the driver ran, or failed to run.
  void acted(String command, String outcome) =>
      _acted.add("- `$command`: $outcome");

  /// Whether the driver has answered or acted since the last exchange.
  bool get hasAnswer => _answer.isNotEmpty || _acted.isNotEmpty;

  /// Whether there is an answer to nothing asked, as one that follows a
  /// hand-off.
  bool get onlyAnswered => hasAnswer && _asked.isEmpty;

  /// The words and the answer as one exchange, clearing both, or null with no
  /// answer yet. An answer that follows a hand-off has no words of its own:
  /// the hand-off's turn said them.
  ChatExchange? take() {
    if (!hasAnswer) return null;
    final heard = _asked.join("\n");
    final said = [
      ..._answer,
      if (_acted.isNotEmpty) _acted.join("\n"),
    ].join("\n\n");
    _asked.clear();
    _answer.clear();
    _acted.clear();
    return ChatExchange(heard: heard, said: said);
  }

  /// [words] became a hand-off's say, not an exchange's. What was asked
  /// beside them still waits for its answer.
  void handedOff(String words) => _asked.removeWhere(words.contains);
}
