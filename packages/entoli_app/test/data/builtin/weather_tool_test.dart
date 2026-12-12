import "dart:convert";

import "package:entoli_core/agent/builtin_agent.dart";
import "package:entoli_core/agent/builtin_options.dart";
import "package:entoli_core/model/agent_backend.dart";
import "package:entoli_core/model/cards/forecast.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/permission.dart";
import "package:file/local.dart";
import "package:flutter_test/flutter_test.dart";
import "package:http/http.dart" as http;
import "package:http/testing.dart";

import "../../fakes.dart";
import "builtin_fakes.dart";

const _forecast = {
  "current": {
    "temperature_2m": 5.1,
    "apparent_temperature": 2.1,
    "relative_humidity_2m": 60,
    "weather_code": 0,
    "wind_speed_10m": 9.0,
    "is_day": 0,
  },
  "daily": {
    "time": ["2026-12-07"],
    "weather_code": [0],
    "temperature_2m_max": [16.0],
    "temperature_2m_min": [5.0],
    "precipitation_probability_max": [0],
  },
};

void main() {
  /// The `weather` call's result, with every request it made to Open-Meteo.
  Future<(ToolResult, List<Uri>)> weather(Map<String, Object?> args) async {
    final asked = <Uri>[];
    final client = MockClient((request) async {
      asked.add(request.url);
      if (request.url.host.startsWith("geocoding")) {
        return http.Response("{}", 200);
      }
      return http.Response(jsonEncode(_forecast), 200);
    });
    final events = await http.runWithClient(
      () => BuiltinAgent(
        fs: const LocalFileSystem(),
        session: BuiltinSession(),
        client: FakeLlmClient([
          [fileCall("weather", args, id: "w1")],
          [saidOnly("done")],
        ]),
        shell: FakeShell((_) => ok("")),
        workspace: ".",
        projectWorkspace: ".",
        model: "fake-model",
        options: const BuiltinOptions(),
        approveMode: ApproveMode.ask,
        approve: (_) async => ApprovalResponse.allow,
        answer: (request) async => request.unanswered,
        webSearch: FakeWebSearch(),
      ).run(userMessage("weather?")).toList(),
      () => client,
    );
    return (events.whereType<ToolResultEvent>().single.result, asked);
  }

  test("coordinates go straight to the forecast, named as given", () async {
    final (result, asked) = await weather({
      "place": "Erimi",
      "latitude": 34.69,
      "longitude": 32.91,
    });

    expect(asked.single.host, "api.open-meteo.com");
    expect(asked.single.queryParameters["temperature_unit"], "celsius");
    final forecast = Forecast.from(result.card!)!;
    expect(forecast.place, "Erimi");
    expect(jsonDecode(result.output), forecast.toJson());
  });

  test("a call with no place is refused before anything is asked", () async {
    final (result, asked) = await weather({"units": "celsius"});

    expect(result.returnCode, isNot(0));
    expect(result.exceptionInfo, contains("`place`"));
    expect(asked, isEmpty);
  });

  test("a place that cannot be found fails with no card", () async {
    final (result, _) = await weather({"place": "Nowhere"});

    expect(result.returnCode, isNot(0));
    expect(result.exceptionInfo, contains("Nowhere"));
    expect(result.card, isNull);
  });
}
