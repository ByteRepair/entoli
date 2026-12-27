import "package:entoli_core/model/room/room_state.dart";
import "package:flutter/foundation.dart";

import "chat_source.dart";

/// One chat's combined read model: its conversation view beside the facts of
/// where it lives. State only — what changes it is the chat's command object,
/// not this.
class ChatModel extends ChangeNotifier {
  ChatModel({required ChatSource source, required ChatFactsSource facts})
    : _chat = source,
      _factsSource = facts {
    _chat.attach();
    _factsSource.attach();
    _chat.changes.addListener(_onSource);
    _factsSource.changes.addListener(_onFacts);
    _state = ChatModelState(view: _chat.state, facts: _factsSource.facts);
  }

  final ChatSource _chat;
  final ChatFactsSource _factsSource;
  late ChatModelState _state;

  ChatModelState get state => _state;

  ChatViewState get view => _state.view;

  ChatFacts get facts => _state.facts;

  void _onSource() => _update(view: _chat.state);

  void _onFacts() => _update(facts: _factsSource.facts);

  void _update({ChatViewState? view, ChatFacts? facts}) {
    _state = ChatModelState(
      view: view ?? _state.view,
      facts: facts ?? _state.facts,
    );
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

/// The immutable snapshot [ChatModel] exposes.
class ChatModelState {
  const ChatModelState({required this.view, required this.facts});

  final ChatViewState view;
  final ChatFacts facts;
}
