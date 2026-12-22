import "package:collection/collection.dart";

import "../chat_log.dart";
import "../models.dart";
import "../reaction.dart";
import "floor.dart";
import "loading.dart";
import "room_log.dart";
import "room_view.dart";

/// Reacting to a message, and taking a reaction back. See "Reactions" in
/// `packages/entoli_core/lib/model/AGENTS.md`.
final class RoomReactions {
  RoomReactions(
    this._view,
    this._log,
    this._floor,
    this._loading, {
    required this._newId,
  });

  final RoomView _view;
  final RoomLog _log;
  final Floor _floor;
  final Loading _loading;
  final String Function() _newId;

  /// Reacts to [messageId] with [reaction], or takes it back where it is
  /// already there. Reacting waits its turn while the room runs; taking back is
  /// a record.
  Future<void> toggle(String messageId, Reaction reaction) async {
    await _loading.done;
    final chat = _view.chat;
    final target = chat?.messages.firstWhereOrNull((m) => m.id == messageId);
    if (chat == null || target == null) return;
    final live = liveReactions(
      chat.messages,
      to: messageId,
      emoji: reaction.emoji,
    ).toList();
    if (live.isNotEmpty) return _retract(live);
    await _floor.sayInTurn(
      chat,
      reactionTo(target, reaction, id: _newId(), at: DateTime.now()),
    );
  }

  Future<void> _retract(List<Message> reactions) async {
    final records = [
      for (final m in reactions)
        RetractRecord(
          messageId: m.id,
          retraction: _floor.drop(m.id)
              ? Retraction.beforeItsTurn
              : Retraction.afterItsTurn,
        ),
    ];
    await _log.append(records);
    for (final r in records) {
      _view.updateMessage(
        r.messageId,
        (m) => m.copyWith(retraction: r.retraction),
      );
    }
  }
}
