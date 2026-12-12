import "dart:convert";

import "package:entoli_core/agent/open_meteo.dart";
import "package:entoli_core/model/cards/forecast.dart";
import "package:flutter_test/flutter_test.dart";
import "package:http/http.dart" as http;
import "package:http/testing.dart";

/// Open-Meteo's two answers, trimmed to what is read.
final _place = {
  "results": [
    {
      "name": "Athens",
      "latitude": 37.98,
      "longitude": 23.73,
      "country": "Greece",
    },
  ],
};

final _forecast = {
  "current": {
    "temperature_2m": 14.2,
    "apparent_temperature": 12.1,
    "relative_humidity_2m": 70,
    "weather_code": 61,
    "wind_speed_10m": 12.3,
    "is_day": 0,
  },
  "daily": {
    "time": ["2026-12-07", "2026-12-08"],
    "weather_code": [3, 95],
    "temperature_2m_max": [16.0, 15.1],
    "temperature_2m_min": [9.0, 8.4],
    "precipitation_probability_max": [20, null],
  },
};

void main() {
  test("a place by name is looked up, then its weather read", () async {
    final asked = <Uri>[];
    final weather = OpenMeteo(
      httpClient: MockClient((request) async {
        asked.add(request.url);
        final body = request.url.host.startsWith("geocoding")
            ? _place
            : _forecast;
        return http.Response(jsonEncode(body), 200);
      }),
    );

    final forecast = await weather.forecast(
      const PlaceName("Athens"),
      TemperatureUnit.fahrenheit,
    );

    expect(asked.first.queryParameters["name"], "Athens");
    expect(asked.last.queryParameters["latitude"], "37.98");
    expect(asked.last.queryParameters["temperature_unit"], "fahrenheit");
    expect(asked.last.queryParameters["wind_speed_unit"], "mph");
    expect(forecast.place, "Athens, Greece");
    expect(forecast.now.sky, Sky.rain);
    expect(forecast.now.isDay, isFalse);
    expect(forecast.days.map((day) => day.sky), [Sky.cloudy, Sky.thunder]);
    expect(forecast.days.last.rainChance, isNull);
  });

  test("coordinates skip the lookup and keep the name given", () async {
    final asked = <Uri>[];
    final weather = OpenMeteo(
      httpClient: MockClient((request) async {
        asked.add(request.url);
        return http.Response(jsonEncode(_forecast), 200);
      }),
    );

    final forecast = await weather.forecast(
      const Coordinates(37.98, 23.73, name: "Home"),
      TemperatureUnit.celsius,
    );

    expect(asked.single.host, "api.open-meteo.com");
    expect(forecast.place, "Home");
  });

  test("a place the geocoder does not know is said so", () async {
    final weather = OpenMeteo(
      httpClient: MockClient((_) async => http.Response("{}", 200)),
    );

    await expectLater(
      weather.forecast(const PlaceName("Nowhere"), TemperatureUnit.celsius),
      throwsA(isA<WeatherError>()),
    );
  });
}
