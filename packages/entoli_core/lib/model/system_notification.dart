/// What the app says to the agent in the conversation, rather than the user,
/// wrapped in a `<system-notification>` tag like Claude Code's task
/// notifications and read off the text, the way `shellBypassCommand` and
/// `wiredSkillFromText` are, so a reload and a resend answer the same.
library;

import "models.dart";
import "prompt_library.dart" show nameOf;

const _tag = "system-notification";

String systemNotification(Iterable<String> lines) =>
    ["<$_tag>", ...lines, "</$_tag>"].join("\n");

bool isSystemNotification(String text) => text.trimLeft().startsWith("<$_tag>");

/// What a notification says, its tags off; left in, the markdown renderer
/// reads the tagged block as HTML and draws nothing.
String systemNotificationBody(String text) {
  var body = text.trim();
  if (body.startsWith("<$_tag>")) body = body.substring(_tag.length + 2);
  if (body.endsWith("</$_tag>")) {
    body = body.substring(0, body.length - _tag.length - 3);
  }
  return body.trim();
}

/// Whether [message] is the app's own notice rather than anything a person
/// said: a notification logged in a user or system role, read off its text.
bool isNotice(Message message) =>
    (message.role == MessageRole.user || message.role == MessageRole.system) &&
    isSystemNotification(message.plainText);

/// Whether a notice [message] is [viewer]'s to read; an unaddressed one is
/// everyone's, as a message with no author is.
bool noticeFor(Message message, String? viewer) {
  final to = message.addressees;
  if (to.isEmpty) return true;
  return viewer != null && to.map(nameOf).contains(viewer);
}
