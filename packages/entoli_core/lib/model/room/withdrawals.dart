import "../chat_log.dart";
import "../models.dart";
import "../sub_agent_log.dart" show replyTo;
import "loading.dart";
import "room_log.dart";
import "room_view.dart";

/// A say asked of the conversation, taken back by whoever asked.
final class Withdrawals {
  Withdrawals(this._view, this._log, this._loading);

  final RoomView _view;
  final RoomLog _log;
  final Loading _loading;

  /// [say], asked of this idle conversation, taken back before its turn:
  /// written down unread by the model, or its cut-off answer closed as
  /// stopped, so nothing carries it on. The room's copy changes before the
  /// write is awaited, so a turn starting meanwhile follows it.
  Future<void> beforeItsTurn(Message say) async {
    await _loading.done;
    final chat = _view.chat;
    if (chat == null || _view.isRunning) return;
    final last = chat.messages.lastOrNull;
    if (chat.unfinished &&
        last != null &&
        replyTo(chat.messages, say.id) == last) {
      _view.updateChat((c) => c.copyWith(unfinished: false, cutOff: false));
      await _log.append([
        ChatRecord.turnEnd(messageId: last.id, reason: TurnEnd.aborted),
      ]);
    } else if (!chat.messages.any((m) => m.id == say.id)) {
      final taken = say.copyWith(retraction: Retraction.beforeItsTurn);
      _view.updateChat((c) => c.copyWith(messages: [...c.messages, taken]));
      await _log.append([
        ...recordsOf([say]),
        RetractRecord(messageId: say.id, retraction: Retraction.beforeItsTurn),
      ]);
    }
  }
}
