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
              if (SyncPeers.outOfReach(peer.status)) peer.deviceId,
          }
        : const <String>{};
    _redials.removeWhere((deviceId, redial) {
      if (wanted.contains(deviceId)) return false;
      redial.cancel();
      return true;
    });
    for (final deviceId in wanted) {
      _redials.putIfAbsent(deviceId, () => _Redial(() => _dial(deviceId)));
    }
  }

  /// The app was opened or came back to: dials whatever is out of reach now.
  void wake() {
    refresh();
    for (final redial in _redials.values) {
      redial.now();
    }
  }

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
  _Redial(this._dial) {
    _schedule();
  }

  static const _first = Duration(seconds: 2);
  static const _longest = Duration(minutes: 5);

  final Future<void> Function() _dial;
  late Timer _timer;
  Duration _delay = _first;
  bool _cancelled = false;

  void _schedule() {
    _timer = Timer(_delay, _try);
    _delay = _delay * 2 < _longest ? _delay * 2 : _longest;
  }

  /// Dials without waiting, where it is not dialling already, and soon again
  /// if that fails: a phone just opened may not be on its network yet.
  void now() {
    _delay = _first;
    if (!_timer.isActive) return;
    _timer.cancel();
    unawaited(_try());
  }

  void cancel() {
    _cancelled = true;
    _timer.cancel();
  }

  Future<void> _try() async {
    try {
      await _dial();
    } on AttemptCancelled {
      // The user disconnected it, so there is nothing to report.
    } catch (error) {
      logFailure("sync", "automatic connection failed", error);
    }
    if (!_cancelled) _schedule();
  }
}
