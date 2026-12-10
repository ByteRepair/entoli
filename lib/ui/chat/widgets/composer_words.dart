import "package:entoli_core/model/goal.dart";
import "package:entoli_core/model/l10n/phrases.dart";
import "package:entoli_core/model/wired_skill.dart";

import "../../../app/composer.dart";
import "../../../core/l10n/phrases.dart";

/// What the composer says about its [ComposerMode].
extension ComposerModeWords on ComposerMode {
  /// The field's hint, where the mode has one of its own; a message's is the
  /// composer's. A callback has none: the field holding one is never empty.
  Phrase? get hint => switch (this) {
    ComposerMode.shell => ChatPhrase.shellCommand,
    ComposerMode.callback || ComposerMode.message => null,
  };

  /// What the send button does, said as its tooltip. [queues] is
  /// [ComposerModel.queues]; [callback] is the callback typed.
  Phrase sendLabel({required bool queues, WiredCall? callback}) =>
      switch (this) {
        ComposerMode.shell => ChatPhrase.run,
        ComposerMode.callback =>
          callback == null ? ChatPhrase.run : callbackSendLabel(callback),
        ComposerMode.message =>
          queues ? ChatPhrase.sendNowReadAtIts : CommonPhrase.send,
      };
}

/// What sending the callback [wired] does, as the send button says it.
Phrase callbackSendLabel(WiredCall wired) => switch (wired.skill) {
  WiredSkill.compact => ChatPhrase.compact,
  WiredSkill.goal => switch (goalCommandOf(wired.arguments)) {
    GoalSet() => ChatPhrase.setGoal,
    GoalResume() => ChatPhrase.resumeGoal,
    GoalPause() => ChatPhrase.pauseGoal,
    GoalClear() => ChatPhrase.clearGoal,
    GoalShow() => ChatPhrase.showGoal,
  },
};
