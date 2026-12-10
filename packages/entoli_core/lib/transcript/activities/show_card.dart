import "../../model/cards/layout.dart" show showCardToolName;
import "../../model/l10n/phrases.dart";
import "../../model/l10n/translation.dart";
import "../reader.dart" show SettingReader;
import "../activity.dart";
import "../translation.dart";
import "tool_run.dart";

/// A `show_card` call reads as the skill and card it showed; the card
/// itself is drawn under it.
final class ShowCardActivity extends ToolActivity {
  const ShowCardActivity();

  @override
  String get tool => showCardToolName;

  @override
  String spoken(Translation tr) => tr(TranscriptPhrase.showedACard);

  @override
  ActivityNode node(SettingReader reader, Run run) {
    final result = run.result;
    final tr = reader.tr;
    final verb = result == null
        ? tr(TranscriptPhrase.showingACard)
        : tr(TranscriptPhrase.card);
    final which = run.call?.argumentsText;
    return LabelNode(
      this,
      run,
      glyph: TranscriptGlyph.skill,
      text: which == null ? verb : "$verb: $which",
      isError: run.failed,
      busy: run.going && result == null,
    );
  }
}
