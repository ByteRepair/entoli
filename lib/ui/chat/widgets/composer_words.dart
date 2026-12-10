import "package:entoli_core/model/goal.dart";
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/wired_skill.dart";

import "../../../app/composer.dart";
import "../../../core/l10n/translation.dart";

/// What the composer says about its [ComposerMode].
extension ComposerModeWords on ComposerMode {
  /// The field's hint, where the mode has one of its own; a message's is the
  /// composer's. A callback has none: the field holding one is never empty.
  Phrase? get hint => switch (this) {
    ComposerMode.shell => Phrase((tr) => tr.chat.shellCommand),
    ComposerMode.callback || ComposerMode.message => null,
  };

  /// What the send button does, said as its tooltip. [queues] is
  /// [ComposerModel.queues]; [callback] is the callback typed.
  Phrase sendLabel({required bool queues, WiredCall? callback}) =>
      switch (this) {
        ComposerMode.shell => Phrase((tr) => tr.chat.run),
        ComposerMode.callback =>
          callback == null
              ? Phrase((tr) => tr.chat.run)
              : callbackSendLabel(callback),
        ComposerMode.message =>
          queues
              ? Phrase((tr) => tr.chat.sendNowReadAtIts)
              : Phrase((tr) => tr.common.send),
      };
}

/// What sending the callback [wired] does, as the send button says it.
Phrase callbackSendLabel(WiredCall wired) => switch (wired.skill) {
  WiredSkill.compact => Phrase((tr) => tr.chat.compact),
  WiredSkill.goal => switch (goalCommandOf(wired.arguments)) {
    GoalSet() => Phrase((tr) => tr.chat.setGoal),
    GoalResume() => Phrase((tr) => tr.chat.resumeGoal),
    GoalPause() => Phrase((tr) => tr.chat.pauseGoal),
    GoalClear() => Phrase((tr) => tr.chat.clearGoal),
    GoalShow() => Phrase((tr) => tr.chat.showGoal),
  },
};
