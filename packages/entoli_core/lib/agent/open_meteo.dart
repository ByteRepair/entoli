import "dart:convert";

import "package:http/http.dart" as http;

import "../model/cards/forecast.dart";

/// Where to ask the weather for: a name to look up, or a point on the map.
sealed class WeatherPlace {
  const WeatherPlace();

  /// What the call's label and the card call it.
  String get label;
}

final class PlaceName extends WeatherPlace {
  const PlaceName(this.name);

  final String name;

  @override
  String get label => name;
}

final class Coordinates extends WeatherPlace {
  const Coordinates(this.latitude, this.longitude, {this.name});

  final double latitude;
  final double longitude;

  /// What to call it on the card; the coordinates where none is given.
  final String? name;

  @override
  String get label => name ?? "$latitude, $longitude";
}

/// A place that could not be found, or a service that would not answer.
class WeatherError implements Exception {
  const WeatherError(this.message);

  final String message;

  @override
  String toString() => message;
}

/// The weather from Open-Meteo: free, no key, plain HTTP. A place given by
/// name is found through its geocoder first.
class OpenMeteo {
  OpenMeteo({
    http.Client? httpClient,
    this.timeout = const Duration(seconds: 15),
  }) : _http = httpClient ?? http.Client();

  final http.Client _http;
  final Duration timeout;

  static const _days = 7;

  Future<Forecast> forecast(WeatherPlace place, TemperatureUnit unit) async {
    final at = switch (place) {
      PlaceName(:final name) => await _geocode(name),
      final Coordinates point => point,
    };
    final json = await _get(
      Uri.https("api.open-meteo.com", "/v1/forecast", {
        "latitude": "${at.latitude}",
        "longitude": "${at.longitude}",
        "current":
            "temperature_2m,apparent_temperature,relative_humidity_2m,"
            "weather_code,wind_speed_10m,is_day",
        "daily":
            "weather_code,temperature_2m_max,temperature_2m_min,"
            "precipitation_probability_max",
        "timezone": "auto",
        "forecast_days": "$_days",
        "temperature_unit": unit.name,
        "wind_speed_unit": unit == TemperatureUnit.celsius ? "kmh" : "mph",
      }),
    );
    final current = json["current"] as Map<String, dynamic>;
    final daily = json["daily"] as Map<String, dynamic>;
    List<dynamic> column(String name) => daily[name] as List;
    final dates = column("time");
    return Forecast(
      place: at.label,
      unit: unit,
      now: CurrentWeather(
        temperature: (current["temperature_2m"] as num).toDouble(),
        feelsLike: (current["apparent_temperature"] as num).toDouble(),
        sky: skyOf(current["weather_code"] as int),
        wind: (current["wind_speed_10m"] as num).toDouble(),
        humidity: (current["relative_humidity_2m"] as num).round(),
        isDay: current["is_day"] == 1,
      ),
      days: [
        for (var i = 0; i < dates.length; i++)
          DayWeather(
            date: DateTime.parse(dates[i] as String),
            high: (column("temperature_2m_max")[i] as num).toDouble(),
            low: (column("temperature_2m_min")[i] as num).toDouble(),
            sky: skyOf(column("weather_code")[i] as int),
            rainChance: (column("precipitation_probability_max")[i] as num?)
                ?.round(),
          ),
      ],
    );
  }

  void close() => _http.close();

  Future<Coordinates> _geocode(String name) async {
    final json = await _get(
      Uri.https("geocoding-api.open-meteo.com", "/v1/search", {
        "name": name,
        "count": "1",
        "format": "json",
      }),
    );
    final found = (json["results"] as List?)?.firstOrNull;
    if (found is! Map<String, dynamic>) {
      throw WeatherError("No place called “$name” was found.");
    }
    final country = found["country"] as String?;
    return Coordinates(
      (found["latitude"] as num).toDouble(),
      (found["longitude"] as num).toDouble(),
      name: [found["name"] as String, ?country].join(", "),
    );
  }

  Future<Map<String, dynamic>> _get(Uri uri) async {
    final response = await _http.get(uri).timeout(timeout);
    if (response.statusCode != 200) {
      throw WeatherError("Open-Meteo returned HTTP ${response.statusCode}.");
    }
    return jsonDecode(response.body) as Map<String, dynamic>;
  }
}

/// A WMO weather code, as Open-Meteo reports the sky, in the app's words.
Sky skyOf(int code) => switch (code) {
  0 => Sky.clear,
  1 || 2 => Sky.partlyCloudy,
  45 || 48 => Sky.fog,
  >= 51 && <= 57 => Sky.drizzle,
  >= 61 && <= 67 => Sky.rain,
  >= 71 && <= 77 || 85 || 86 => Sky.snow,
  >= 80 && <= 82 => Sky.showers,
  >= 95 => Sky.thunder,
  _ => Sky.cloudy,
};
