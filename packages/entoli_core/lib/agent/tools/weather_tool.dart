import "dart:convert";

import "../../model/agent_backend.dart";
import "../../model/cards/forecast.dart";
import "../../model/l10n/translation.dart";
import "../../model/shell.dart";
import "../../model/tool_arg.dart";
import "../llm/llm_client.dart";
import "../open_meteo.dart";
import "../tool_outcome.dart" show toolRan;
import "agent_tool.dart";
import "turn.dart";

/// The weather now and for the week at a place, drawn for the user as a
/// card. Offered with the web tools, since it asks a service on the web.
class WeatherTool extends AgentTool {
  WeatherTool(super.offer);

  @override
  String get name => weatherToolName;

  @override
  ToolGroup get group => ToolGroup.web;

  /// Follows the web search setting on purpose: it is a call to a service
  /// on the web, which a user who turned the web off did not want made.
  @override
  bool get offered => offer.caps.webSearch;

  @override
  Phrase get runningLabel => Phrase((tr) => tr.transcript.checkingTheWeather);

  @override
  String get fragment => "`weather` for the forecast at a place";

  @override
  String get description =>
      "Get the current weather and a 7-day forecast. Give `place` as a city "
      "name, or `latitude` and `longitude` with `place` as what to call it. "
      "For the weather where the user is, read the device's location where "
      "you can, or ask them; never guess the place from what you know about "
      "them.";

  @override
  Map<String, dynamic> get schema => {
    "type": "object",
    "properties": {
      "place": {"type": "string", "description": "A city or place name."},
      "latitude": {"type": "number"},
      "longitude": {"type": "number"},
      "units": {
        "type": "string",
        "enum": [for (final unit in TemperatureUnit.values) unit.name],
        "description": "Celsius unless the user uses Fahrenheit.",
      },
    },
  };

  @override
  Stream<AgentEvent> run(LlmToolCall call, Turn turn) async* {
    final args = decodeArgs(call.argumentsJson) ?? const {};
    final place = _placeOf(args);
    if (place == null) {
      yield* toolRejected(
        call,
        "The $weatherToolName tool takes a `place`, or a `latitude` and "
        "`longitude`.",
      );
      return;
    }
    final unit = TemperatureUnit.values.asNameMap()[args["units"]];
    yield toolCalled(call, place.label);
    final weather = OpenMeteo();
    try {
      final forecast = await weather.forecast(
        place,
        unit ?? TemperatureUnit.celsius,
      );
      final output = jsonEncode(forecast.toJson());
      yield ToolResultEvent(
        toolRan(
          call,
          ShellResult(returnCode: 0, output: output),
          card: forecast.card,
        ),
      );
    } on WeatherError catch (e) {
      yield toolFailed(call, e.message);
    } on Object catch (e) {
      yield toolFailed(call, "The weather could not be read: $e");
    } finally {
      weather.close();
    }
  }

  static WeatherPlace? _placeOf(Map<String, dynamic> args) {
    final name = switch (args["place"]) {
      final String name when name.trim().isNotEmpty => name.trim(),
      _ => null,
    };
    return switch ((args["latitude"], args["longitude"])) {
      (final num latitude, final num longitude) => Coordinates(
        latitude.toDouble(),
        longitude.toDouble(),
        name: name,
      ),
      _ when name != null => PlaceName(name),
      _ => null,
    };
  }
}
