import "package:entoli_core/model/models.dart";

/// What the user asked Cephalon, and what the driver said and did since: one
/// exchange in the chat once both sides are there.
class CephalonTranscript {
  final _asked = <String>[];
  final _answer = <String>[];
  final _acted = <String>[];

  /// The user's words for the exchange being built.
  void asked(String words) => _asked.add(words);

  /// Something the driver said.
  void answered(String text) => _answer.add(text);

  /// A command the driver ran, or failed to run.
  void acted(String command, String outcome) =>
      _acted.add("- `$command`: $outcome");

  /// Whether the driver has answered or acted since the last exchange.
  bool get hasAnswer => _answer.isNotEmpty || _acted.isNotEmpty;

  /// The words and the answer as one exchange, clearing both, or null where
  /// either side is empty.
  ChatExchange? take() {
    if (_asked.isEmpty || (_answer.isEmpty && _acted.isEmpty)) return null;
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

  /// The user's words became a hand-off's say, not an exchange's.
  void clearAsked() => _asked.clear();
}
