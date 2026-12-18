import "package:entoli_core/agent/integrations/integration.dart";
import "package:entoli_core/agent/integrations/location/location_integration.dart";

import "apple_location.g.dart";

/// The location from CoreLocation, on iOS and macOS.
class AppleLocation extends LocationIntegration {
  final _api = AppleLocationApi();

  @override
  Future<ConnectorAccess> access() async => _access(await _api.access());

  @override
  Future<ConnectorAccess> requestAccess() async =>
      _access(await _api.requestAccess());

  @override
  Future<void> openSystemSettings() => _api.openSystemSettings();

  @override
  Future<DeviceLocation> read() async {
    final fix = await _api.current();
    return DeviceLocation(
      latitude: fix.latitude,
      longitude: fix.longitude,
      accuracyMeters: fix.accuracyMeters,
      place: DeviceLocation.placeOf([fix.city, fix.region, fix.country]),
      approximate: false,
    );
  }

  static ConnectorAccess _access(AppleLocationAccess access) =>
      switch (access) {
        AppleLocationAccess.granted => ConnectorAccess.granted,
        AppleLocationAccess.notAsked => ConnectorAccess.notAsked,
        AppleLocationAccess.denied => ConnectorAccess.denied,
        AppleLocationAccess.restricted => ConnectorAccess.restricted,
      };
}
