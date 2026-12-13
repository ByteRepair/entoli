import "dart:async";

import "package:collection/collection.dart";

import "chat_log.dart";
import "models.dart";

/// Records added to a sub-agent's transcript, numbered from [from]: the count
/// the transcript held before them. [agentId] is the sub-agent's id, the
/// `task` call that started it.
typedef SubAgentAppend = ({
  String chatId,
  String agentId,
  int from,
  List<ChatRecord> records,
});

/// The transcripts of the sub-agents running now, held in memory as they are
/// written, and every append as it lands. What the `task` drawer follows, here
/// and on a paired device; a run that is over is read off disk instead.
///
/// Appends are numbered rather than only ordered because a reader takes its
/// snapshot and subscribes at two different moments, and the stream delivers
/// later than it is written to. [growTranscript] is how a reader reconciles.
class SubAgentFeed {
  final _held = <(String, String), List<ChatRecord>>{};
  final _appends = StreamController<SubAgentAppend>.broadcast();

  Stream<SubAgentAppend> get appends => _appends.stream;

  /// [agentId]'s transcript so far, or null where it is not running here.
  List<ChatRecord>? held(String chatId, String agentId) {
    final records = _held[(chatId, agentId)];
    return records == null ? null : List.unmodifiable(records);
  }

  bool holds(String chatId, String agentId) =>
      _held.containsKey((chatId, agentId));

  /// Start holding a run, from what its log already has: a sub-agent carried
  /// on adds to the transcript it was killed in.
  void open(String chatId, String agentId, List<ChatRecord> existing) =>
      _held[(chatId, agentId)] = [...existing];

  /// [records] were written. A `turnEnd` is the run over, and its transcript
  /// is the file's to answer for from then on.
  void add(String chatId, String agentId, List<ChatRecord> records) {
    final key = (chatId, agentId);
    final held = _held[key];
    if (held == null || records.isEmpty) return;
    final from = held.length;
    held.addAll(records);
    if (records.any((r) => r is TurnEndRecord)) _held.remove(key);
    if (!_appends.isClosed) {
      _appends.add((
        chatId: chatId,
        agentId: agentId,
        from: from,
        records: records,
      ));
    }
  }

  Future<void> close() => _appends.close();
}

/// The reply in a sub-agent's transcript that answers [callId] — the
/// `task` that started it or a `send_message` that carried it on — and
/// whether its turn has ended. See [replyTo].
({Message? message, bool ended}) exchangeIn(
  List<ChatRecord> records,
  String callId,
) {
  final reply = replyTo(replay(records), callId);
  return (
    message: reply,
    ended:
        reply != null &&
        records.any((r) => r is TurnEndRecord && r.messageId == reply.id),
  );
}

/// The reply in [messages] that answers the say named [sayId]: the reply
/// after it, or, where it reached the agent while it worked, the reply it
/// steered. A sub-agent transcript from before follow-ups holds one reply,
/// itself named after its `task`.
Message? replyTo(List<Message> messages, String sayId) {
  final at = messages.indexWhere((m) => m.id == sayId);
  if (at >= 0 && messages[at].role == MessageRole.assistant) {
    return messages[at];
  }
  if (at >= 0) {
    return messages
        .skip(at + 1)
        .firstWhereOrNull((m) => m.role == MessageRole.assistant);
  }
  return messages.firstWhereOrNull(
    (m) => m.parts.whereType<SteerPart>().any((p) => p.message.id == sayId),
  );
}

/// [held] with an append numbered from [from] added: what it already has is
/// skipped, and null is a gap — records were missed, so read it again.
List<ChatRecord>? growTranscript(
  List<ChatRecord> held,
  int from,
  List<ChatRecord> records,
) {
  if (from > held.length) return null;
  final skip = held.length - from;
  if (skip >= records.length) return held;
  return [...held, ...records.skip(skip)];
}
