import "package:entoli_core/model/l10n/translation.dart" show Phrase;
import "package:entoli_core/model/live_voice.dart" show LiveFailure;
import "package:flutter/services.dart" show PlatformException;

import "../../core/l10n/translation.dart";

/// What the user can do about a host's failure, by the code its native half
/// gave. `invalid` and `hotkey` are the model's or the system's, with
/// nothing to act on, and read as the failure itself.
Phrase? cephalonFailure(Object error) => switch (error) {
  PlatformException(code: "ownWindow") => Phrase(
    (tr) => tr.chat.cephalonOwnWindow,
  ),
  PlatformException(code: "noWindow") => Phrase(
    (tr) => tr.chat.cephalonNoWindow,
  ),
  PlatformException(code: "capture") => Phrase(
    (tr) => tr.chat.cephalonCannotCapture,
  ),
  PlatformException(code: "denied") => Phrase((tr) => tr.chat.cephalonDenied),
  PlatformException(code: "taken") => Phrase((tr) => tr.settings.shortcutTaken),
  PlatformException(code: "hotkey") => Phrase(
    (tr) => tr.settings.shortcutRefused,
  ),
  _ => LiveFailure.wordsOf(error),
};
