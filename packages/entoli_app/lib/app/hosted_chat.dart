import "package:entoli_core/model/answer.dart";
import "package:entoli_core/model/chat_log.dart" show TurnEnd;
import "package:entoli_core/model/models.dart";
import "package:entoli_core/transcript/turn_driver.dart";

/// A chat as this device runs it — its own, or its copy of a paired
/// device's: a [TurnDriver], and what only the device running it can do —
/// nothing here crosses to a paired device. What drives a chat with
/// no page in front of it (a trigger, voice, a mirror's requests, the app
/// going away) holds this; a page holds a `DeviceChat`.
abstract interface class HostedChat implements TurnDriver {
  /// [spoken] where the words were heard rather than typed.
  @override
  Future<void> send(
    String text, {
    List<Attachment> attachments,
    bool queue,
    bool spoken,
  });

  /// What the user said aloud and the voice of a live conversation said back
  /// by itself: kept as a message and its reply with no turn, or read by the
  /// agent with the next spoken say where a turn runs.
  Future<void> exchange(VoiceExchange exchange);

  /// What a sub-session is told by the chat that started it, and its answer.
  Future<Answer> ask(Message say);

  /// Completes with the last [TurnEnd] when every turn in flight now is over.
  /// Null where nothing is running.
  Future<TurnEnd?>? get turnDone;

  /// The text of the newest message: the reply, while one turn runs.
  String get replyText;

  /// Sends [text] and hands back the wait for the answer to the say it made;
  /// null for a command, once its turn, if any, has opened.
  Future<Future<Answer>?> sendAnswered(String text);

  /// Stop every turn so that it can be carried on later, as the app going
  /// away stops them. [abort] is the user's stop.
  Future<void> interrupt();

  /// An integration is this device's, so a request for one is answered only
  /// where the chat runs.
  Future<void> answerIntegration(String requestId, IntegrationAnswer answer);

  /// Tries the chat's compaction again after one failed.
  Future<void> retryCompaction();

  /// Take [written], the chat's state as something else just saved it.
  void applyState(ChatState written);

  void applyTitle(String title);
}
