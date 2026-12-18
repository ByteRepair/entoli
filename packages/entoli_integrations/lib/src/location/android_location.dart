import "package:entoli_core/agent/integrations/integration.dart";
import "package:entoli_core/agent/integrations/location/location_integration.dart";

import "android_location.g.dart";

/// The location from Android's `LocationManager`.
class AndroidLocation extends LocationIntegration {
  final _api = AndroidLocationApi();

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

  static ConnectorAccess _access(AndroidLocationAccess access) =>
      switch (access) {
        AndroidLocationAccess.granted => ConnectorAccess.granted,
        AndroidLocationAccess.notAsked => ConnectorAccess.notAsked,
        AndroidLocationAccess.denied => ConnectorAccess.denied,
      };
}
