import "formatting.dart" show nonBlank;
import "goal.dart";
import "models.dart";
import "reaction.dart";
import "wired_skill.dart";

/// What [m] said, as another model is shown the end of a conversation: a
/// prompt's words or a reply's answer, whole. Null where it said nothing to
/// show.
String? turnText(Message m) {
  final text = switch (m.role) {
    MessageRole.user when m.isPrompt => _userSaid(m.plainText),
    MessageRole.assistant => m.finalText,
    _ => null,
  };
  return text == null ? null : nonBlank(text);
}

/// [text] as the model is shown it: a goal's objective rather than the
/// command, and nothing of a command no model answered.
String? _userSaid(String text) {
  if (!answeredByModel(text)) return null;
  return switch (wiredSkillFromText(text)) {
    null => text,
    final wired => switch (goalCommandOf(wired.arguments)) {
      GoalSet(:final objective) => objective,
      _ => null,
    },
  };
}
