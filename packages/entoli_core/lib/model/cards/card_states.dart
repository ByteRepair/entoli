import "dart:convert";

import "package:collection/collection.dart";

/// A chat's `sm.json`: the state each of its dynamic cards was moved to, by
/// the call whose result shows the card. A card with no entry stands as it
/// was shown. One small document beside the log rather than records in it,
/// so pressing a card a thousand times does not grow the conversation. See
/// "Cards" in `packages/entoli_core/lib/transcript/AGENTS.md`.
final class CardStates {
  const CardStates([this._byCall = const {}]);

  static const none = CardStates();

  /// The most the whole file may be, so it is always small enough to send
  /// whole.
  static const maxBytes = 64 * 1024;

  final Map<String, Map<String, dynamic>> _byCall;

  /// The state the card on [callId]'s result was moved to, or null.
  Map<String, dynamic>? of(String callId) => _byCall[callId];

  bool get isEmpty => _byCall.isEmpty;

  /// With [callId]'s card moved to [state], or back to as shown where it is
  /// null. Null where that would make the file larger than [maxBytes].
  CardStates? moved(String callId, Map<String, dynamic>? state) {
    final next = CardStates({
      for (final MapEntry(:key, :value) in _byCall.entries)
        if (key != callId) key: value,
      callId: ?state,
    });
    return utf8.encode(next.encode()).length > maxBytes ? null : next;
  }

  /// Without the states of [callIds], whose calls are gone.
  CardStates without(Set<String> callIds) => CardStates({
    for (final MapEntry(:key, :value) in _byCall.entries)
      if (!callIds.contains(key)) key: value,
  });

  String encode() => jsonEncode(_byCall);

  /// The file's [text], or none where it is missing or does not parse: a card
  /// then stands as it was shown, which is what a lost state means.
  factory CardStates.parse(String? text) {
    if (text == null) return none;
    try {
      return CardStates.fromJson(jsonDecode(text) as Map<String, dynamic>);
    } on Object {
      return none;
    }
  }

  factory CardStates.fromJson(Map<String, dynamic> json) => CardStates({
    for (final MapEntry(:key, :value) in json.entries)
      if (value is Map<String, dynamic>) key: value,
  });

  Map<String, dynamic> toJson() => _byCall;

  @override
  bool operator ==(Object other) =>
      other is CardStates &&
      const DeepCollectionEquality().equals(_byCall, other._byCall);

  @override
  int get hashCode => const DeepCollectionEquality().hash(_byCall);
}
