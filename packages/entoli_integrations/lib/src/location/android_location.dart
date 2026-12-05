import "package:entoli_core/agent/integrations/integration.dart";
import "package:entoli_core/agent/integrations/location/location_integration.dart";

import "android_location.g.dart";

/// The location from Android's `LocationManager`.
class AndroidLocation extends LocationIntegration {
  final _api = AndroidLocationApi();

  @override
  Future<IntegrationAccess> access() async => _access(await _api.access());

  @override
  Future<IntegrationAccess> requestAccess() async =>
      _access(await _api.requestAccess());

  @override
  Future<void> openSystemSettings() => _api.openSystemSettings();

  @override
  Future<DeviceLocation> current() async {
    final fix = await _api.current();
    return DeviceLocation(
      latitude: fix.latitude,
      longitude: fix.longitude,
      accuracyMeters: fix.accuracyMeters,
      place: fix.place,
      approximate: false,
    );
  }

  static IntegrationAccess _access(AndroidLocationAccess access) =>
      switch (access) {
        AndroidLocationAccess.granted => IntegrationAccess.granted,
        AndroidLocationAccess.notAsked => IntegrationAccess.notAsked,
        AndroidLocationAccess.denied => IntegrationAccess.denied,
      };
}
