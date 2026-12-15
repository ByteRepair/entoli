import "package:collection/collection.dart";

import "live_voice.dart" show LiveSpeaker;

/// What one side said in a live conversation, kept on the log as a
/// `callEvent` keyed by its own id: part of the chat's history and no part of
/// what the agent is sent, since a projection reads messages. An older build
/// or peer keeps it unread, where a record type of its own would stop their
/// reader.
final class Caption {
  const Caption({
    required this.id,
    required this.speaker,
    required this.text,
    required this.at,
    this.after,
  });

  /// The `callEvent` kind they are logged as.
  static const eventKind = "caption";

  final String id;
  final LiveSpeaker speaker;
  final String text;

  /// When it started being said, which orders the ones after one message.
  final DateTime at;

  /// The chat's last message then; null before the first.
  final String? after;

  Caption saying(String text) =>
      Caption(id: id, speaker: speaker, text: text, at: at, after: after);

  Map<String, dynamic> toJson() => {
    "speaker": speaker.name,
    "text": text,
    "at": at.toUtc().toIso8601String(),
    "after": ?after,
  };

  /// The one logged as [data] under [id], or null where this build cannot
  /// read it.
  static Caption? parse(String id, Map<String, dynamic> data) {
    if (data case {
      "speaker": final String who,
      "text": final String text,
      "at": final String at,
    }) {
      final speaker = LiveSpeaker.values.asNameMap()[who];
      final moment = DateTime.tryParse(at);
      if (speaker == null || moment == null) return null;
      return Caption(
        id: id,
        speaker: speaker,
        text: text,
        at: moment,
        after: switch (data["after"]) {
          final String after => after,
          _ => null,
        },
      );
    }
    return null;
  }
}

/// A chat's.
extension Captions on Iterable<Caption> {
  /// Those with something in them, by when each started being said.
  List<Caption> get oldestFirst =>
      where((c) => c.text.isNotEmpty).sortedBy((c) => c.at);

  /// With [caption] instead of what it said before, oldest first.
  List<Caption> having(Caption caption) =>
      [...where((c) => c.id != caption.id), caption].oldestFirst;
}
