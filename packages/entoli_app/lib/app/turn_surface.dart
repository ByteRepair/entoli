import "package:entoli_core/model/ask.dart" show AskRequest;
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/models.dart" show ToolApproval;
import "package:entoli_core/model/room/room_state.dart";

/// What a running turn puts on screen above whatever answers it, the same in
/// the chat page and voice mode.
extension type const TurnSurfaceModel(ChatViewState view) {
  /// The offer to carry on an interrupted turn, only while nothing runs: the
  /// offer and the work are never both on screen.
  ({DateTime startedAt, Phrase? notice})? get resume {
    final chat = view.chat;
    if (chat == null || !chat.unfinished || view.isRunning || view.compacting) {
      return null;
    }
    return (
      startedAt: chat.messages.last.createdAt,
      notice: view.unfinishedNotice,
    );
  }

  /// What the turn waits to be told. One panel, the first turn's: a room with
  /// two asking is a round that misfired.
  AskRequest? get asked => view.roomPhase == RoomPhase.waitingOnYou
      ? view.questions.values.expand((q) => q).firstOrNull
      : null;

  Iterable<ToolApproval> get approvals =>
      view.approvals.values.expand((a) => a);
}
