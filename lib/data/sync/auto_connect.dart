import "dart:async";

import "package:flutter/foundation.dart";
import "package:entoli_core/model/log.dart";

import "attempts.dart" show AttemptCancelled;
import "peers.dart";

/// Keeps every paired device connected without Connect being pressed: dials
/// one that is out of reach, at longer and longer intervals, until it
/// answers. A device the user disconnected is left alone.
///
/// Nothing addresses one but [refresh] and [wake]: it is read into being by
/// `autoConnectProvider` and thereafter listens to [_peers].
class AutoConnect {
  AutoConnect({
    required this._peers,
    required this._dial,
    required this._enabled,
  }) {
    _peers.addListener(refresh);
    wake();
  }

  final ValueListenable<Map<String, PeerState>> _peers;
  final Future<void> Function(String deviceId) _dial;
  final bool Function() _enabled;
  final _redials = <String, _Redial>{};

  /// Matches the redials to the devices that want one, as the statuses and
  /// the setting now stand.
  void refresh() {
    final wanted = _enabled()
        ? {
            for (final peer in _peers.value.values)
              if (_outOfReach(peer.status)) peer.deviceId,
          }
        : const <String>{};
    _redials.removeWhere((deviceId, redial) {
      if (wanted.contains(deviceId)) return false;
      redial.cancel();
      return true;
    });
    for (final deviceId in wanted) {
      _redials.putIfAbsent(
        deviceId,
        () => _Redial(() => _dial(deviceId))..schedule(),
      );
    }
  }

  /// The app was opened or came back to: dials whatever is out of reach now.
  void wake() {
    refresh();
    for (final redial in _redials.values) {
      redial.now();
    }
  }

  static bool _outOfReach(PeerStatus status) => switch (status) {
    PeerStatus.offline || PeerStatus.error => true,
    PeerStatus.online ||
    PeerStatus.connecting ||
    PeerStatus.disconnected => false,
  };

  void dispose() {
    _peers.removeListener(refresh);
    for (final redial in _redials.values) {
      redial.cancel();
    }
    _redials.clear();
  }
}

/// One device's dials, spaced further apart each time one fails.
class _Redial {
  _Redial(this._dial);

  static const _first = Duration(seconds: 2);
  static const _longest = Duration(minutes: 5);

  final Future<void> Function() _dial;
  Duration _delay = _first;
  Timer? _timer;
  bool _dialling = false;
  bool _cancelled = false;

  void schedule() {
    _timer?.cancel();
    _timer = Timer(_delay, _try);
    _delay = _delay * 2 < _longest ? _delay * 2 : _longest;
  }

  void now() {
    _delay = _first;
    _timer?.cancel();
    unawaited(_try());
  }

  void cancel() {
    _cancelled = true;
    _timer?.cancel();
  }

  Future<void> _try() async {
    if (_dialling) return;
    _dialling = true;
    try {
      await _dial();
    } on AttemptCancelled {
      // The user's, or a newer attempt's: the status says what to do next.
    } catch (error) {
      logFailure("sync", "automatic connection failed", error);
    }
    _dialling = false;
    if (!_cancelled) schedule();
  }
}
