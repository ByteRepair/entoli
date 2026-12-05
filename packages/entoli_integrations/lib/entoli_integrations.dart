/// The platforms' halves of the integrations, each over its own Pigeon
/// contract in `pigeons/`. See `lib/AGENTS.md`.
library;

import "dart:io";

import "package:entoli_core/agent/integrations/integration.dart";
import "package:entoli_core/agent/integrations/location/ip_location.dart";

import "src/location/android_location.dart";
import "src/location/apple_location.dart";

/// The integrations this device implements, one per kind. Where the
/// platform has its own source the core's fallback is not offered beside
/// it: the agent is never handed a guess where a fix was there to be had.
List<Integration> deviceIntegrations() => [
  if (Platform.isIOS || Platform.isMacOS)
    AppleLocation()
  else if (Platform.isAndroid)
    AndroidLocation()
  else
    IpLocation(),
];
