import "../model/l10n/translation.dart";
import "activity.dart" show ActivityDetail, TranscriptGlyph;

/// What a change to the chat's tracked work is drawn as: its glyph, whether it
/// failed, the one-line label and the detail it opens. `GoalRow` and `PlanRow`
/// are the rows that carry one, both a row of the conversation and — where the
/// change landed inside a reply still being written — an insert in that
/// reply's layout (`MarkInsert`). See "Tracked work" in
/// `packages/entoli_core/lib/model/goals.md`.
abstract interface class WorkRow {
  TranscriptGlyph get glyph;
  bool get isError;
  String label(Translations tr);
  ActivityDetail detail(Translations tr);
}
