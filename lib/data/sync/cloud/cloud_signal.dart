import "dart:convert";

/// One side of a dial as a note on the cloud board: an offer, or the answer
/// to it, which carries the offer's [id].
class CloudSignal {
  CloudSignal({required this.id, required this.sdp}) : sentAt = DateTime.now();

  CloudSignal._(this.id, this.sdp, this.sentAt);

  /// How long an offer is waited on, and worth answering: long enough to
  /// wake a phone.
  static const life = Duration(seconds: 45);

  final String id;
  final String sdp;
  final DateTime sentAt;

  bool get isStale => DateTime.now().difference(sentAt).abs() > life;

  String encode() => jsonEncode({
    "id": id,
    "sdp": sdp,
    "sentAt": sentAt.toUtc().toIso8601String(),
  });

  /// The signal in a note, or null where there is none.
  static CloudSignal? decode(String? text) {
    if (text == null) return null;
    try {
      final json = jsonDecode(text) as Map<String, dynamic>;
      return CloudSignal._(
        json["id"] as String,
        json["sdp"] as String,
        DateTime.parse(json["sentAt"] as String),
      );
    } catch (_) {
      return null;
    }
  }
}

/// A paired device's dial, found on the board.
class CloudOffer {
  const CloudOffer({
    required this.deviceId,
    required this.sdp,
    required this.reply,
  });

  final String deviceId;
  final String sdp;

  /// Leaves the device the answer.
  final Future<void> Function(String sdp) reply;
}
