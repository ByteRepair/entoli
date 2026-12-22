import "l10n/translation.dart";

/// Which view a launch from the system's assistant gesture opens. Declaration
/// order is the order the settings page offers them in.
///
/// A separate enum rather than a bool, so a third view can join without the
/// setting changing shape. See issue #54.
enum AssistantView {
  chat,
  voice;

  Phrase get label => Phrase(
    (tr) => switch (this) {
      chat => tr.model.chatView,
      voice => tr.model.voiceView,
    },
  );
}
