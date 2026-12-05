import "dart:async";
import "dart:convert";

import "../../../model/agent_backend.dart";
import "../../llm/llm_client.dart";
import "../../tools/agent_tool.dart";
import "../../tools/turn.dart";
import "../integration.dart";

const locationKind = IntegrationKind(
  id: "location",
  label: "Location",
  description:
      "Lets the agent read where this device is, for questions like the "
      "weather or what is nearby.",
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
class LocationGetTool extends IntegrationTool {
  LocationGetTool(super.offer, this.integration);

  @override
  final LocationIntegration integration;

  @override
  String get name => locationGetName;

  @override
  String get runningLabel => "Finding the location";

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
  Map<String, dynamic> get schema => const {"type": "object", "properties": {}};

  @override
  Stream<AgentEvent> run(LlmToolCall call, Turn turn) async* {
    yield toolCalled(call);
    try {
      final location = await integration.current();
      yield toolOk(call, jsonEncode(location.toJson()));
    } catch (e) {
      yield toolFailed(call, "The location could not be read: $e");
    }
  }
}
