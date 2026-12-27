import "package:entoli_core/model/room/room_state.dart";
import "package:flutter/foundation.dart";

import "chat_source.dart";

/// A chat that runs here: its room's view, as the room writes it. The host
/// owns the room; this holds the snapshot the model reads.
class LocalChatSource implements ChatSource {
  final _state = ValueNotifier<ChatViewState>(ChatViewState());

  @override
  ChatViewState get state => _state.value;

  @override
  Listenable get changes => _state;

  @override
  void attach() {}

  @override
  void detach() {}

  /// The room's state changed; [next] is the whole of it.
  void show(ChatViewState next) => _state.value = next;
}
