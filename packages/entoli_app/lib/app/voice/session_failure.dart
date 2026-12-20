import "package:entoli_core/model/cephalon/desktop_host.dart"
    show DesktopFailure;
import "package:entoli_core/model/l10n/translation.dart" show Phrase, Verbatim;
import "package:entoli_core/model/live_voice.dart" show LiveFailure;

import "../../core/l10n/translation.dart";

/// What the user is told of a session's failure. A desktop host's goes by the
/// code its native half gave: one with nothing to act on, such as `invalid`,
/// reads as the native half's own message.
Phrase sessionFailure(Object error) => switch (error) {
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
