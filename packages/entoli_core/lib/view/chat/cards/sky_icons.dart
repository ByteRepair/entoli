import "package:flutter/material.dart";

import "../../../model/cards/forecast.dart" show Sky;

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
