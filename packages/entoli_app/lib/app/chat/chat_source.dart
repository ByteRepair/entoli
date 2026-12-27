import "package:entoli_core/model/room/room_state.dart";
import "package:flutter/foundation.dart";

import "../../data/sync/copy_transfers.dart" show CopyProgress;
import "../devices/device.dart" show Access;

/// One chat's conversation view from its source: the snapshot, and what says
/// it changed. [attach] starts the source (following a mirror, opening a
/// room); [detach] lets it go.
abstract interface class ChatSource {
  ChatViewState get state;

  Listenable get changes;

  void attach();
  void detach();
}

/// What the paired-device side says about a chat beside its conversation:
/// where it runs, whether that device can be written to, whether a copy is
/// kept here, and how far one crossing has got.
class ChatFacts {
  const ChatFacts({
    this.runsOn,
    this.homeName,
    this.online = false,
    this.kept = false,
    this.copied = false,
    this.progress,
  });

  /// This device's own.
  const ChatFacts.here()
    : runsOn = null,
      homeName = null,
      online = true,
      kept = false,
      copied = false,
      progress = null;

  /// The paired device its turns run on; null for this device's own and a
  /// copy's.
  final String? runsOn;

  /// What that device is called; null where this device.
  final String? homeName;

  /// Whether its home device can be written to now.
  final bool online;

  /// Whether a copy of it is kept here for when that device is away.
  final bool kept;

  /// Whether the copy kept here is the chat for now: read, written and run
  /// here.
  final bool copied;

  /// How far a copy's files have got across, while one is crossing.
  final CopyProgress? progress;

  bool get runsHere => runsOn == null;

  bool get livesHere => runsHere && !copied;

  Access get access =>
      runsHere || copied || online ? Access.full : Access.readOnly;

  @override
  bool operator ==(Object other) =>
      other is ChatFacts &&
      other.runsOn == runsOn &&
      other.homeName == homeName &&
      other.online == online &&
      other.kept == kept &&
      other.copied == copied &&
      other.progress == progress;

  @override
  int get hashCode =>
      Object.hash(runsOn, homeName, online, kept, copied, progress);
}

/// Where a chat's [ChatFacts] come from.
abstract interface class ChatFactsSource {
  ChatFacts get facts;

  Listenable get changes;

  void attach();
  void detach();
}

/// Facts that never change, for a chat whose home is this device.
class HereChatFactsSource implements ChatFactsSource {
  static final _quiet = _QuietListenable();

  @override
  ChatFacts get facts => const ChatFacts.here();

  @override
  Listenable get changes => _quiet;

  @override
  void attach() {}

  @override
  void detach() {}
}

/// Facts read from a listenable, for the provider layer's bridge.
class ValueChatFactsSource implements ChatFactsSource {
  ValueChatFactsSource(this._value);

  final ValueListenable<ChatFacts> _value;

  @override
  ChatFacts get facts => _value.value;

  @override
  Listenable get changes => _value;

  @override
  void attach() {}

  @override
  void detach() {}
}

class _QuietListenable implements Listenable {
  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}
