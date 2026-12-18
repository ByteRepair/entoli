import "package:flutter/material.dart";

import "../../../model/cards/forecast.dart";
import "../../../model/date_words.dart" show shortDate, shortWeekday;
import "../../translation.dart";
import "card_frame.dart";
import "card_renderer.dart";
import "sky_icons.dart";

class ForecastRenderer extends CardRenderer<Forecast> {
  const ForecastRenderer() : super(Forecast.kindName, Forecast.from);

  @override
  Widget build(BuildContext context, Forecast data, String chatId) =>
      ForecastCard(data);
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
                    Text(
                      now.sky.label.said(context.tr),
                      style: theme.textTheme.bodyMedium,
                    ),
                    Text(
                      context.tr.view.feelsFeelsWindWindUnit(
                        feels: _degrees(now.feelsLike),
                        humidity: now.humidity,
                        unit: unit.windUnit,
                        wind: now.wind.round(),
                      ),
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
        shortDate(day.date, context.tr),
        day.sky.label.said(context.tr),
        if (rain != null && rain > 0)
          context.tr.view.rainChanceOfRain(rain: rain),
      ].join(" · "),
      child: Column(
        children: [
          Text(
            isToday
                ? context.tr.model.today
                : shortWeekday(day.date, context.tr),
            style: small,
          ),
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
