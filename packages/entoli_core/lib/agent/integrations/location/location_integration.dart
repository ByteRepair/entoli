import "dart:async";

import "../../../model/l10n/translation.dart";
import "../../tools/agent_tool.dart";
import "../integration.dart";

final locationKind = IntegrationKind(
  id: "location",
  label: Phrase((tr) => tr.catalog.location),
  description: Phrase((tr) => tr.catalog.letsTheAgentReadWhere),
);

const locationGetName = "location_get";

/// Where the device is, as one reading.
class DeviceLocation {
  const DeviceLocation({
    required this.latitude,
    required this.longitude,
    this.accuracyMeters,
    this.place,
    required this.approximate,
  });

  final double latitude;
  final double longitude;

  /// The radius the reading is good to, where the source says.
  final double? accuracyMeters;

  /// The town, region and country, where the source names them.
  final String? place;

  /// A guess from the network rather than a fix from the device: good to a
  /// city at best.
  final bool approximate;

  /// The parts a source names, the town before the country, each once: a
  /// city-state's region is its city.
  static String? placeOf(Iterable<String?> parts) {
    final named = {
      for (final part in parts)
        if (part != null && part.isNotEmpty) part,
    };
    return named.isEmpty ? null : named.join(", ");
  }

  Map<String, Object> toJson() => {
    "latitude": latitude,
    "longitude": longitude,
    "accuracy_meters": ?accuracyMeters?.round(),
    "place": ?place,
    "approximate": approximate,
  };
}

/// The device's location, read by the agent. A device has one source: the
/// platform's own where it has one, and the IP address where it does not —
/// never the guess where the fix is there to be had.
abstract class LocationIntegration extends Integration {
  LocationIntegration({DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;
  Future<DeviceLocation>? _reading;

  /// When [_reading] arrived; null while it is still on its way.
  DateTime? _readAt;

  @override
  IntegrationKind get kind => locationKind;

  @override
  bool get trusted => true;

  /// How long one reading stands. A person moves less often than a turn
  /// asks, and a fix and its place name each cost a request.
  Duration get freshFor => const Duration(minutes: 2);

  /// The location, read again only once the last reading is stale. Calls
  /// that overlap — a turn and its sub-agents — share one reading, and a
  /// reading that failed is not kept.
  Future<DeviceLocation> current() {
    final reading = _reading, at = _readAt;
    if (reading != null && (at == null || _clock().difference(at) < freshFor)) {
      return reading;
    }
    final next = _reading = read();
    _readAt = null;
    unawaited(_settle(next));
    return next;
  }

  /// Dates [reading] once it arrives, or forgets it if it failed.
  Future<void> _settle(Future<DeviceLocation> reading) async {
    try {
      await reading;
      if (identical(_reading, reading)) _readAt = _clock();
    } catch (_) {
      if (identical(_reading, reading)) _reading = null;
    }
  }

  /// One reading from this device's source.
  Future<DeviceLocation> read();

  @override
  List<AgentTool> tools(ToolOffer offer) => [LocationGetTool(offer, this)];
}

/// Reads the location. Not gated: switching the integration on was the
/// consent, and a banner before every weather question would make it
/// useless.
class LocationGetTool extends IntegrationReadTool {
  LocationGetTool(super.offer, this.integration);

  @override
  final LocationIntegration integration;

  @override
  String get name => locationGetName;

  @override
  Phrase get runningLabel => Phrase((tr) => tr.transcript.findingTheLocation);

  @override
  String get fragment =>
      "`$locationGetName` to find where the user is, for anything that "
      "depends on it";

  @override
  String get description =>
      "Read where the user's device is: latitude, longitude and, where "
      "known, the place's name. Use it when the answer depends on where the "
      "user is — the weather, the time, what is nearby — rather than asking "
      "them. `approximate: true` means it was guessed from the network and "
      "is good to a city at best.";

  @override
  String get failure => "The location could not be read";

  @override
  Future<Object?> perform(void request) async =>
      (await integration.current()).toJson();
}
