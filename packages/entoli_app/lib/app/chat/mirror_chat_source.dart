import "dart:async";

import "package:entoli_core/model/ask.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/room/room_state.dart";
import "package:entoli_core/model/sync/protocol.dart" show SyncSteering;
import "package:entoli_core/model/turn_action.dart" show CallControls;
import "package:flutter/foundation.dart";

import "../../data/sync/sync_hub.dart";
import "chat_source.dart";

/// A mirrored chat's conversation as its home device sends it. Follows the
/// chat while attached and shows what the protocol carries; anything it does
/// not send is not here to derive.
class MirrorChatSource implements ChatSource {
  MirrorChatSource(this._hub, this.chatId, {required String Function() offline})
    : _offlineStatus = offline;

  final SyncHub _hub;
  final String chatId;
  final String Function() _offlineStatus;
  final _state = ValueNotifier<ChatViewState>(ChatViewState(mirrored: true));
  StreamSubscription<String>? _sub;
  var _attached = false;

  @override
  ChatViewState get state => _state.value;

  @override
  Listenable get changes => _state;

  @override
  void attach() {
    if (_attached) return;
    _attached = true;
    _hub.followChat(chatId);
    _sub = _hub.mirrorUpdates.where((id) => id == chatId).listen((_) {
      if (_attached) _state.value = _viewOf();
    });
    _state.value = _viewOf();
  }

  @override
  void detach() {
    if (!_attached) return;
    _attached = false;
    unawaited(_sub?.cancel());
    _sub = null;
    _hub.unfollowChat(chatId);
  }

  ChatViewState _viewOf() {
    final mirror = _hub.mirror(chatId);
    if (mirror == null) return ChatViewState(mirrored: true);
    final online = _hub.isChatOnline(chatId);
    return ChatViewState(
      mirrored: true,
      chat: mirror.chat,
      isRunning: online && mirror.running,
      // A mirror sees one turn, the home device's — keyed by that turn's
      // own reply, the shape the state asks for.
      approvals: online ? {"mirror": mirror.approvals} : const {},
      // Rebuilt from the call's own arguments rather than from a second
      // encoding of the questions — the same string the home device read.
      questions: online
          ? {
              "mirror": [
                for (final asked in mirror.asks)
                  AskRequest(
                    id: asked.id,
                    questions: askQuestionsFrom(asked.argumentsJson),
                    argumentsJson: asked.argumentsJson,
                  ),
              ],
            }
          : const {},
      retry: online ? mirror.retry : null,
      runningSubAgents: online
          ? {for (final agent in mirror.runningSubAgents) agent.id: agent}
          : const {},
      // Steered says are not on the log until read: the home device sends
      // them with the turn's state, and a verb names one by its id.
      steering: online
          ? [for (final say in mirror.steering) _steered(say)]
          : const [],
      // What the home device's turn is waiting on, as its room holds it: a
      // card's Stop or Run in the background is a verb sent there.
      actions: online
          ? {
              for (final agent in mirror.runningSubAgents)
                agent.callId: _RemoteCall(
                  _hub,
                  chatId,
                  agent.callId,
                  canBackground: !agent.background,
                ),
              for (final call in mirror.calls)
                call: _RemoteCall(_hub, chatId, call, canBackground: true),
            }
          : const {},
      // Offline outranks whatever the turn was last saying: a status line from
      // before the connection dropped is a turn claiming to still be alive,
      // and an approval nothing can carry the answer to is worse than none.
      status: online ? mirror.status : _offlineStatus(),
    );
  }

  static final _epoch = DateTime.fromMillisecondsSinceEpoch(0);

  /// A steered say as the tray draws it: what it says and the id a verb
  /// names.
  static Message _steered(SyncSteering say) => Message(
    id: say.id,
    role: MessageRole.user,
    createdAt: _epoch,
    parts: [MessagePart.text(text: say.text)],
  );
}

/// A call on the home device's running turn as this device's card sees it:
/// what the user may do is a verb the home device serves.
class _RemoteCall implements CallControls {
  _RemoteCall(
    this._hub,
    this._chatId,
    this._callId, {
    required this.canBackground,
  });

  final SyncHub _hub;
  final String _chatId;
  final String _callId;

  @override
  bool get canStop => true;

  @override
  final bool canBackground;

  @override
  Future<void> stop() => _hub.stopCallRemote(_chatId, _callId);

  @override
  Future<bool> background() async {
    if (!canBackground) return false;
    await _hub.backgroundCallRemote(_chatId, _callId);
    return true;
  }

  @override
  bool operator ==(Object other) =>
      other is _RemoteCall &&
      other._chatId == _chatId &&
      other._callId == _callId &&
      other.canBackground == canBackground;

  @override
  int get hashCode => Object.hash(_chatId, _callId, canBackground);
}
