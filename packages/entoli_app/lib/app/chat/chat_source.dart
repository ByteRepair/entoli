import "package:entoli_core/model/room/room_state.dart";
import "package:flutter/foundation.dart";

import "../../data/sync/copy_transfers.dart" show CopyProgress;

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
/// whether its turns run here, and how far a copy's files have got.
class ChatFacts {
  const ChatFacts({this.runsHere = true, this.progress});

  /// Whether it runs here: this device's own, or the copy kept of a paired
  /// device's chat while that device is away.
  final bool runsHere;

  /// How far a copy's files have got across, while one is crossing.
  final CopyProgress? progress;

  @override
  bool operator ==(Object other) =>
      other is ChatFacts &&
      other.runsHere == runsHere &&
      other.progress == progress;

  @override
  int get hashCode => Object.hash(runsHere, progress);
}

/// Where a chat's [ChatFacts] come from.
abstract interface class ChatFactsSource {
  ChatFacts get facts;

  Listenable get changes;

  void attach();
  void detach();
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
