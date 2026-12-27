import "package:entoli_core/model/room/room_state.dart";
import "package:flutter/foundation.dart";

import "chat_source.dart";

/// One chat's combined read model: its conversation view beside the facts of
/// where it lives. State only — what changes it is the chat's command object,
/// not this.
class ChatData extends ChangeNotifier {
  ChatData({required ChatSource source, required ChatFactsSource facts})
    : _chat = source,
      _factsSource = facts {
    _chat.attach();
    _factsSource.attach();
    _chat.changes.addListener(_onSource);
    _factsSource.changes.addListener(_onFacts);
    _state = ChatSnapshot(view: _chat.state, facts: _factsSource.facts);
  }

  final ChatSource _chat;
  final ChatFactsSource _factsSource;
  late ChatSnapshot _state;

  ChatSnapshot get state => _state;

  ChatViewState get view => _state.view;

  ChatFacts get facts => _state.facts;

  void _onSource() => _refresh();

  void _onFacts() => _refresh();

  void _refresh() {
    _state = ChatSnapshot(view: _chat.state, facts: _factsSource.facts);
    notifyListeners();
  }

  @override
  void dispose() {
    _chat.changes.removeListener(_onSource);
    _factsSource.changes.removeListener(_onFacts);
    _chat.detach();
    _factsSource.detach();
    super.dispose();
  }
}

/// The immutable snapshot [ChatData] exposes.
class ChatSnapshot {
  const ChatSnapshot({required this.view, required this.facts});

  final ChatViewState view;
  final ChatFacts facts;
}
