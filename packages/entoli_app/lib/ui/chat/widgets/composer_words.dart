import "package:entoli_core/model/goal.dart";
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/plan.dart";
import "package:entoli_core/model/wired_skill.dart";

import "../../../app/composer.dart";
import "../../../core/l10n/translation.dart";

extension ComposerModeWords on ComposerMode {
  /// The field's hint where the mode has one of its own; a callback has none,
  /// as its field is never empty.
  Phrase? get hint => switch (this) {
    ComposerMode.shell => Phrase((tr) => tr.chat.shellCommand),
    ComposerMode.callback || ComposerMode.message => null,
  };

  /// What the send button does, as its tooltip; [queues] is
  /// [ComposerModel.queues].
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

Phrase callbackSendLabel(WiredCall wired) => switch (wired.skill) {
  WiredSkill.compact => Phrase((tr) => tr.chat.compact),
  WiredSkill.goal => switch (GoalCommand.parse(wired.arguments)) {
    GoalSet() => Phrase((tr) => tr.chat.setGoal),
    GoalResume() => Phrase((tr) => tr.chat.resumeGoal),
    GoalPause() => Phrase((tr) => tr.chat.pauseGoal),
    GoalClear() => Phrase((tr) => tr.chat.clearGoal),
    GoalShow() => Phrase((tr) => tr.chat.showGoal),
  },
  WiredSkill.plan => switch (PlanCommand.parse(wired.arguments)) {
    PlanResume() => Phrase((tr) => tr.chat.resumePlan),
    PlanPause() => Phrase((tr) => tr.chat.pausePlan),
    PlanClear() => Phrase((tr) => tr.chat.clearPlan),
    PlanShow() => Phrase((tr) => tr.chat.showPlan),
  },
};
