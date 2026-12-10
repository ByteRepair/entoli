import "../l10n/translation.dart";
import "../models.dart" show ToolCard;
import "../date_words.dart" show wireDate;
import "card_data.dart";

/// The tool a forecast comes from.
const weatherToolName = "weather";

/// The sky in words the app owns, so a card reads the same whichever
/// weather service wrote it.
enum Sky {
  clear,
  partlyCloudy,
  cloudy,
  fog,
  drizzle,
  rain,
  snow,
  showers,
  thunder;

  Phrase get label => Phrase(
    (tr) => switch (this) {
      Sky.clear => tr.model.clearSky,
      Sky.partlyCloudy => tr.model.partlyCloudy,
      Sky.cloudy => tr.model.cloudy,
      Sky.fog => tr.model.fog,
      Sky.drizzle => tr.model.drizzle,
      Sky.rain => tr.model.rain,
      Sky.snow => tr.model.snow,
      Sky.showers => tr.model.showers,
      Sky.thunder => tr.model.thunderstorm,
    },
  );
}

enum TemperatureUnit {
  celsius("°C", "km/h"),
  fahrenheit("°F", "mph");

  const TemperatureUnit(this.symbol, this.windUnit);

  final String symbol;

  /// The wind speed unit that goes with it.
  final String windUnit;
}

/// The weather at a place: now, and the days ahead.
class Forecast extends CardData {
  const Forecast({
    required this.place,
    required this.unit,
    required this.now,
    required this.days,
  }) : super(kindName, schema);

  static const kindName = "entoli.weather";

  static const schema = 1;

  /// "Athens, Greece".
  final String place;
  final TemperatureUnit unit;
  final CurrentWeather now;

  /// Today first.
  final List<DayWeather> days;

  @override
  Map<String, Object?> toJson() => {
    "place": place,
    "unit": unit.name,
    "now": now.toJson(),
    "days": [for (final day in days) day.toJson()],
  };

  static Forecast? from(ToolCard card) => readCard(
    card,
    kindName,
    schema,
    (json) => Forecast(
      place: json["place"] as String,
      unit: TemperatureUnit.values.byName(json["unit"] as String),
      now: CurrentWeather.fromJson(json["now"] as Map<String, dynamic>),
      days: [
        for (final day in json["days"] as List)
          DayWeather.fromJson(day as Map<String, dynamic>),
      ],
    ),
  );
}

class CurrentWeather {
  const CurrentWeather({
    required this.temperature,
    required this.feelsLike,
    required this.sky,
    required this.wind,
    required this.humidity,
    this.isDay = true,
  });

  final double temperature;
  final double feelsLike;
  final Sky sky;
  final double wind;

  /// Relative humidity, in percent.
  final int humidity;
  final bool isDay;

  Map<String, Object?> toJson() => {
    "temperature": temperature,
    "feels_like": feelsLike,
    "sky": sky.name,
    "wind": wind,
    "humidity": humidity,
    "is_day": isDay,
  };

  factory CurrentWeather.fromJson(Map<String, dynamic> json) => CurrentWeather(
    temperature: (json["temperature"] as num).toDouble(),
    feelsLike: (json["feels_like"] as num).toDouble(),
    sky: Sky.values.byName(json["sky"] as String),
    wind: (json["wind"] as num).toDouble(),
    humidity: json["humidity"] as int,
    isDay: json["is_day"] as bool? ?? true,
  );
}

class DayWeather {
  const DayWeather({
    required this.date,
    required this.high,
    required this.low,
    required this.sky,
    this.rainChance,
  });

  final DateTime date;
  final double high;
  final double low;
  final Sky sky;

  /// The chance of rain, in percent, where the service gives one.
  final int? rainChance;

  Map<String, Object?> toJson() => {
    "date": wireDate(date),
    "high": high,
    "low": low,
    "sky": sky.name,
    "rain_chance": ?rainChance,
  };

  factory DayWeather.fromJson(Map<String, dynamic> json) => DayWeather(
    date: DateTime.parse(json["date"] as String),
    high: (json["high"] as num).toDouble(),
    low: (json["low"] as num).toDouble(),
    sky: Sky.values.byName(json["sky"] as String),
    rainChance: json["rain_chance"] as int?,
  );
}
