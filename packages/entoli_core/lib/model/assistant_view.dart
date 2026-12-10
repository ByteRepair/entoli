import "l10n/phrases.dart";

/// Which view a launch from the system's assistant gesture opens. Declaration
/// order is the order the settings page offers them in.
///
/// A separate enum rather than a bool: voice mode is a second view rather than
/// the negation of chat, and the setting is structured so a third can join
/// without the field changing shape. See issue #54.
enum AssistantView {
  chat(ModelPhrase.chatView),
  voice(ModelPhrase.voiceView);

  const AssistantView(this.label);

  final Phrase label;
}
