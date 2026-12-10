import "../../model/cards/forecast.dart" show weatherToolName;
import "../../model/l10n/translation.dart";
import "../reader.dart" show SettingReader;
import "../activity.dart";
import "../translation.dart";
import "tool_run.dart";

/// A `weather` call reads as the place it asked about; the forecast itself
/// is the card under it.
final class WeatherActivity extends ToolActivity {
  const WeatherActivity();

  @override
  String get tool => weatherToolName;

  @override
  String spoken(Translation tr) => tr("Checked the weather");

  @override
  ActivityNode node(SettingReader reader, Run run) {
    final result = run.result;
    final tr = reader.tr;
    final verb = result == null ? tr("Checking the weather") : tr("Weather");
    final place = run.call?.argumentsText;
    return LabelNode(
      this,
      run,
      glyph: TranscriptGlyph.weather,
      text: place == null ? verb : "$verb: $place",
      isError: run.failed,
      busy: run.going && result == null,
    );
  }
}
