import "package:entoli_core/model/answer.dart";
import "package:entoli_core/model/caption.dart";
import "package:entoli_core/model/chat_log.dart" show TurnEnd;
import "package:entoli_core/model/models.dart";
import "package:entoli_core/transcript/turn_driver.dart";

/// A chat as this device runs it — its own, or its copy of a paired
/// device's: a [TurnDriver], and what only the device running it can do —
/// nothing here crosses to a paired device. What drives a chat with
/// no page in front of it (a trigger, voice, a mirror's requests, the app
/// going away) holds this; a page holds a `DeviceChat`.
abstract interface class HostedChat implements TurnDriver {
  /// [spoken] where the words were heard rather than typed, [relayed] where a
  /// live conversation handed them over: see `Message.relayed`.
  @override
  Future<void> send(
    String text, {
    List<Attachment> attachments,
    bool queue,
    bool spoken,
    String? relayed,
  });

  /// Keep what was said aloud, in the chat's history.
  Future<void> keepCaption(Caption caption);

  /// Show what is being said aloud, until it is kept. With nothing in it, it
  /// is taken off.
  void showCaption(Caption caption);

  /// What a sub-session is told by the chat that started it, and its answer.
  Future<Answer> ask(Message say);

  /// Completes with the last [TurnEnd] when every turn in flight now is over.
  /// Null where nothing is running.
  Future<TurnEnd?>? get turnDone;

  /// The text of the newest message: the reply, while one turn runs.
  String get replyText;

  /// Stop every turn so that it can be carried on later, as the app going
  /// away stops them. [abort] is the user's stop.
  Future<void> interrupt();

  /// An integration is this device's, so a request for one is answered only
  /// where the chat runs.
  Future<void> answerIntegration(String requestId, IntegrationAnswer answer);

  /// Take [written], the chat's state as something else just saved it.
  void applyState(ChatState written);

  void applyTitle(String title);
}
