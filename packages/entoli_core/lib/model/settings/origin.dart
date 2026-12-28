/// Whose settings an address names: this device's, or a paired device's.
final class SettingsOrigin {
  const SettingsOrigin._(this.deviceId);

  /// A paired device's, by the id it is known by.
  const SettingsOrigin.device(String this.deviceId);

  /// This device's own.
  static const here = SettingsOrigin._(null);

  /// Null for this device.
  final String? deviceId;

  bool get isHere => deviceId == null;

  @override
  bool operator ==(Object other) =>
      other is SettingsOrigin && other.deviceId == deviceId;

  @override
  int get hashCode => deviceId.hashCode;

  @override
  String toString() => deviceId ?? "here";
}
