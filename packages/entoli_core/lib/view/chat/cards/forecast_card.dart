import "package:flutter/material.dart";

import "../../../model/cards/forecast.dart";
import "../../../model/date_words.dart" show shortDate, shortWeekday;
import "card_frame.dart";
import "card_renderer.dart";

class ForecastRenderer extends CardRenderer<Forecast> {
  const ForecastRenderer() : super(Forecast.kindName, Forecast.from);

  @override
  Widget build(BuildContext context, Forecast data) => ForecastCard(data);
}

/// The weather now, large, and the week under it, one column a day.
class ForecastCard extends StatelessWidget {
  const ForecastCard(this.forecast, {super.key});

  final Forecast forecast;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final now = forecast.now;
    final unit = forecast.unit;
    return CardFrame(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(forecast.place, style: theme.textTheme.titleSmall),
          const SizedBox(height: 6),
          Row(
            children: [
              Icon(iconOfSky(now.sky, day: now.isDay), size: 40),
              const SizedBox(width: 12),
              Text(
                _degrees(now.temperature),
                style: theme.textTheme.headlineLarge,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(now.sky.label, style: theme.textTheme.bodyMedium),
                    Text(
                      "Feels ${_degrees(now.feelsLike)} · "
                      "Wind ${now.wind.round()} ${unit.windUnit} · "
                      "Humidity ${now.humidity}%",
                      style: theme.textTheme.bodySmall?.copyWith(color: muted),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (forecast.days.isNotEmpty) ...[
            const CardRule(),
            Row(
              children: [
                for (final (i, day) in forecast.days.indexed)
                  Expanded(child: _Day(day, isToday: i == 0)),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// One day of the week ahead: its name, the sky, the high and the low.
class _Day extends StatelessWidget {
  const _Day(this.day, {required this.isToday});

  final DayWeather day;
  final bool isToday;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final small = theme.textTheme.labelSmall;
    final rain = day.rainChance;
    return Tooltip(
      message: [
        shortDate(day.date),
        day.sky.label,
        if (rain != null && rain > 0) "$rain% chance of rain",
      ].join(" · "),
      child: Column(
        children: [
          Text(isToday ? "Today" : shortWeekday(day.date), style: small),
          const SizedBox(height: 4),
          Icon(iconOfSky(day.sky), size: 20),
          const SizedBox(height: 4),
          Text(_degrees(day.high), style: theme.textTheme.labelMedium),
          Text(
            _degrees(day.low),
            style: small?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

String _degrees(double value) => "${value.round()}°";

IconData iconOfSky(Sky sky, {bool day = true}) => switch (sky) {
  Sky.clear => day ? Icons.wb_sunny_outlined : Icons.nightlight_outlined,
  Sky.partlyCloudy => Icons.wb_cloudy_outlined,
  Sky.cloudy => Icons.cloud_outlined,
  Sky.fog => Icons.foggy,
  Sky.drizzle => Icons.grain,
  Sky.rain => Icons.water_drop_outlined,
  Sky.snow => Icons.ac_unit,
  Sky.showers => Icons.umbrella_outlined,
  Sky.thunder => Icons.thunderstorm_outlined,
};
