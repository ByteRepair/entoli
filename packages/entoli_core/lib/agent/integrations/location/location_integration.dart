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
  @override
  IntegrationKind get kind => locationKind;

  Future<DeviceLocation> current();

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
