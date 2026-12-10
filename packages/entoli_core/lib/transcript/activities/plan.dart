import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../model/l10n/phrases.dart";
import "../../model/l10n/translation.dart";
import "../../model/plan.dart";
import "../../model/tool_arg.dart";
import "../reader.dart" show SettingReader;
import "../activity.dart";
import "../host.dart";
import "../translation.dart";
import "tool_run.dart";

/// The plan's own steps — `plan_add`, `plan_next`, `plan_done` — are not
/// worth saying aloud: the plan presented is.
final class QuietPlanActivity extends ToolActivity {
  const QuietPlanActivity(this.tool);

  @override
  final String tool;

  @override
  String? spoken(Translation tr) => null;
}

/// The plan put to the user is what the turn stopped to show, not activity on
/// the way to a reply: shown as the plan itself, read off the file, until the
/// call fails.
final class PresentPlanActivity extends ToolActivity {
  const PresentPlanActivity();

  @override
  String get tool => presentPlanToolName;

  @override
  String spoken(Translation tr) => tr(TranscriptPhrase.presentedThePlan);

  @override
  bool important(Run run) => !run.failed;

  @override
  ActivityNode node(SettingReader reader, Run run) {
    final call = run.call;
    if (run.failed || call == null) return super.node(reader, run);
    // Read off the file rather than the call, so it shows where the work
    // stands now, and is built again as the plan moves.
    final plan = reader.watch(
      reader.read(transcriptHostProvider).plan(run.chatId),
    );
    return PlanNode(
      this,
      run,
      title:
          stringArg(call.argumentsJson, "title") ??
          reader.tr(TranscriptPhrase.plan),
      sections: plan.value,
      progress: planProgressLine(
        reader.tr,
        plan.value,
        loading: plan.isLoading,
      ),
    );
  }
}

/// The line under a plan's title.
String planProgressLine(
  Translation tr,
  List<PlanSection>? sections, {
  required bool loading,
}) {
  if (sections != null) {
    final (done, total) = sectionsProgress(sections);
    return tr(TranscriptPhrase.doneOfTotalTasksDone, {
      "done": done,
      "total": total,
    });
  }
  // A mirror's first read is a round trip to the home device.
  return loading
      ? tr(TranscriptPhrase.readingThePlan)
      : tr(TranscriptPhrase.thePlanCouldNotBe);
}
