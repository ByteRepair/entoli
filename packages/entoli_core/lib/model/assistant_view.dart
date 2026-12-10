import "l10n/translation.dart";

/// Which view a launch from the system's assistant gesture opens. Declaration
/// order is the order the settings page offers them in.
///
/// A separate enum rather than a bool: voice mode is a second view rather than
/// the negation of chat, and the setting is structured so a third can join
/// without the field changing shape. See issue #54.
enum AssistantView {
  chat,
  voice;

  Phrase get label => Phrase(
    (tr) => switch (this) {
      AssistantView.chat => tr.model.chatView,
      AssistantView.voice => tr.model.voiceView,
    },
  );
}
