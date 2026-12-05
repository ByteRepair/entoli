import "dart:convert";

import "package:http/http.dart" as http;

import "../integration.dart";
import "location_integration.dart";

/// The location guessed from the IP address, by ipinfo.io: a device with no
/// location service of its own — a Linux or Windows desktop — has this and
/// nothing better. It is never bound where the platform has a fix, so the
/// agent is not handed a guess when a fix was there to be had.
class IpLocation extends LocationIntegration {
  IpLocation({http.Client? httpClient, DateTime Function()? clock})
    : _http = httpClient ?? http.Client(),
      _clock = clock ?? DateTime.now;

  static final _endpoint = Uri.https("ipinfo.io", "/json");

  /// How long one answer stands. An address moves less often than a turn
  /// asks, and the free tier is rate limited.
  static const _fresh = Duration(minutes: 10);

  final http.Client _http;
  final DateTime Function() _clock;
  ({DateTime at, DeviceLocation location})? _last;

  @override
  String get description =>
      "Lets the agent read roughly where you are, for questions like the "
      "weather. This device has no location service, so it is guessed from "
      "your IP address by ipinfo.io and is good to a city at best.";

  /// No system permission stands between the app and the network.
  @override
  Future<IntegrationAccess> access() async => IntegrationAccess.granted;

  @override
  Future<IntegrationAccess> requestAccess() async => IntegrationAccess.granted;

  @override
  Future<void> openSystemSettings() async {}

  @override
  Future<DeviceLocation> current() async {
    final now = _clock();
    if (_last case (
      :final at,
      :final location,
    ) when now.difference(at) < _fresh) {
      return location;
    }
    final response = await _http
        .get(_endpoint, headers: const {"Accept": "application/json"})
        .timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) {
      throw Exception("ipinfo.io answered ${response.statusCode}");
    }
    final location = parse(response.body);
    _last = (at: now, location: location);
    return location;
  }

  /// ipinfo.io's answer: `loc` is "latitude,longitude", and the place is
  /// what of city, region and country it names.
  static DeviceLocation parse(String body) {
    final json = jsonDecode(body) as Map<String, dynamic>;
    final loc = (json["loc"] as String? ?? "").split(",");
    final latitude = loc.length == 2 ? double.tryParse(loc[0]) : null;
    final longitude = loc.length == 2 ? double.tryParse(loc[1]) : null;
    if (latitude == null || longitude == null) {
      throw const FormatException("ipinfo.io named no location");
    }
    // A city-state's region is its city: each part once.
    final place = {
      for (final key in ["city", "region", "country"])
        if (json[key] case final String part when part.isNotEmpty) part,
    }.join(", ");
    return DeviceLocation(
      latitude: latitude,
      longitude: longitude,
      place: place.isEmpty ? null : place,
      approximate: true,
    );
  }
}
