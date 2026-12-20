import "package:entoli_core/agent/llm/llm_client.dart";
import "package:entoli_core/model/cephalon/desktop_host.dart"
    show DesktopPicture;

/// What the screenshot driver's model is sent again at each step, kept short:
/// only the newest pictures stay, and the oldest instructions are forgotten.
class PictureHistory {
  /// Pictures kept; older ones become a stub.
  static const keptPictures = 3;

  /// Messages of earlier instructions kept as a new one starts, so it can
  /// refer to them.
  static const keptMessages = 40;
  static const earlierPicture = "[earlier picture]";

  final _messages = <LlmMessage>[];
  var _pictures = 0;

  Iterable<LlmMessage> get messages => _messages;

  void add(LlmMessage message) => _messages.add(message);

  /// [picture], sent with [text].
  void show(DesktopPicture picture, String text) {
    _messages.add(
      LlmMessage(
        role: LlmRole.user,
        text: text,
        attachments: [
          LlmAttachment(
            filename: "screen-${++_pictures}.jpg",
            mimeType: "image/jpeg",
            bytes: picture.jpeg,
          ),
        ],
      ),
    );
    _prune();
  }

  /// Takes back the last message, which came to nothing.
  void takeBack() => _messages.removeLast();

  /// Forgets the oldest of what went before this instruction, from a picture
  /// on, so no reply is kept without what it answered.
  void trim() {
    final over = _messages.length - keptMessages;
    if (over <= 0) return;
    final from = _messages.indexWhere((m) => m.role == LlmRole.user, over);
    _messages.removeRange(0, from < 0 ? _messages.length : from);
  }

  /// Takes the bytes out of all but the last [keptPictures] pictures.
  void _prune() {
    var kept = 0;
    for (var i = _messages.length - 1; i >= 0; i--) {
      final message = _messages[i];
      if (message.attachments.isEmpty) continue;
      if (++kept <= keptPictures) continue;
      _messages[i] = message.copyWith(
        text: "$earlierPicture\n${message.text}",
        attachments: const [],
      );
    }
  }
}
