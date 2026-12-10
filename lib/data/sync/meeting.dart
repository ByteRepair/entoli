import "attempts.dart";

/// What two devices are connecting for, and the secret they prove they
/// share when they do.
sealed class Meeting {
  const Meeting(this.psk);

  final String psk;

  /// Throws where the connection is no longer wanted.
  void check() {}

  /// Has calling the connection off [close] what it is made over.
  void closeOnStop(Future<void> Function() close) {}
}

/// Two devices that do not know each other yet, whose users compare codes.
final class FirstPairing extends Meeting {
  const FirstPairing(super.psk);
}

/// Two that are paired, each held to the key the other paired with.
final class Reconnect extends Meeting {
  const Reconnect(this._attempt, super.psk);

  final Attempt _attempt;

  String get deviceId => _attempt.deviceId;

  /// Whether it may wake the device.
  bool get wakes => _attempt.wakes;

  /// The device was found, and is about to be sent the offer.
  void reached() => _attempt.reached();

  @override
  void check() => _attempt.check();

  @override
  void closeOnStop(Future<void> Function() close) =>
      _attempt.closeOnStop(close);
}
