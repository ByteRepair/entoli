import "../../model/plan.dart";
import "../reader.dart" show SettingReader;
import "../activity.dart";
import "../translation.dart";
import "tool_run.dart";

/// A `present_plan` call reads as the plan being put to the user; the plan
/// itself is the card under it, snapshotted when the call started.
final class PresentPlanActivity extends ToolActivity {
  const PresentPlanActivity();

  @override
  String get tool => presentPlanToolName;

  @override
  ActivityNode node(SettingReader reader, Run run) {
    final tr = reader.tr;
    return LabelNode(
      this,
      run,
      glyph: TranscriptGlyph.plan,
      text: run.result == null
          ? tr.transcript.presentingThePlan
          : tr.transcript.plan,
      isError: run.failed,
      busy: run.going && run.result == null,
    );
  }
}
