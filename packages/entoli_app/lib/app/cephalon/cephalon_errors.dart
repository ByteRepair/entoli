import "package:entoli_core/model/l10n/translation.dart" show Phrase, Verbatim;
import "package:entoli_core/model/live_voice.dart" show LiveFailure;
import "package:flutter/services.dart" show PlatformException;

import "../../core/l10n/translation.dart";

/// What the user can do about a host's failure, by the code its native half
/// gave. Any other code, `invalid` among them, has nothing to act on and
/// reads as the native half's own message.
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
  PlatformException(:final message?) when message.isNotEmpty => Verbatim(
    message,
  ),
  _ => LiveFailure.wordsOf(error),
};
