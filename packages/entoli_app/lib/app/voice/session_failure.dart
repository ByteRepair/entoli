import "package:entoli_core/model/cephalon/desktop_host.dart"
    show DesktopFailure;
import "package:entoli_core/model/l10n/translation.dart" show Phrase, Verbatim;
import "package:entoli_core/model/live_voice.dart" show LiveFailure;

import "../../core/l10n/translation.dart";

/// What the user can do about a host's failure, by the code its native half
/// gave. Any other code, `invalid` among them, has nothing to act on and
/// reads as the native half's own message.
Phrase? cephalonFailure(Object error) => switch (error) {
  DesktopFailure(code: "ownWindow") => Phrase(
    (tr) => tr.chat.cephalonOwnWindow,
  ),
  DesktopFailure(code: "noWindow") => Phrase((tr) => tr.chat.cephalonNoWindow),
  DesktopFailure(code: "capture") => Phrase(
    (tr) => tr.chat.cephalonCannotCapture,
  ),
  DesktopFailure(code: "denied") => Phrase((tr) => tr.chat.cephalonDenied),
  DesktopFailure(code: "taken") => Phrase((tr) => tr.settings.shortcutTaken),
  DesktopFailure(code: "hotkey") => Phrase((tr) => tr.settings.shortcutRefused),
  DesktopFailure(:final message) when message.isNotEmpty => Verbatim(message),
  _ => LiveFailure.wordsOf(error),
};
