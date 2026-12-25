import "../chat_repository.dart";
import "../models.dart";
import "../wired_skill.dart" show isCommand;
import "floor.dart";
import "room_host.dart";
import "room_view.dart";
import "turn.dart";

/// What is said to a turn while it runs, read at its next step rather than
/// after it. See "Steering a turn" in
/// `packages/entoli_core/lib/model/room/AGENTS.md`.
final class Steers {
  Steers(
    this._view,
    this._repo,
    this._chatId,
    this._turns,
    this._floor,
    this._settings, {
    required this._withdrawn,
  });

  final RoomView _view;
  final ChatRepository _repo;
  final String _chatId;
  final Turns _turns;
  final Floor _floor;
  final RoomSettings _settings;

  /// [says] were taken back: nothing answers them.
  final void Function(List<Message> says) _withdrawn;

  /// The running turn [say] would steer: its one addressee's. None for a
  /// command, a say naming several members, or one whose addressee is not
  /// speaking — those wait their turn.
  Turn? turnFor(Message say) {
    final chat = _view.chat;
    if (chat == null || isCommand(say.plainText)) return null;
    if (say.addressees.length > 1) return null;
    final turn = _turns.of(_settings.rosterOf(chat).answering(say));
    // One being stopped reads no more: the say is the next sitting's.
    return turn == null || turn.isStopped ? null : turn;
  }

  /// Hand [say] to the running turn it addresses. False where there is none
  /// to take it.
  bool offer(Message say) {
    final turn = turnFor(say);
    if (turn == null || !turn.steers.offer(say)) return false;
    show();
    return true;
  }

  /// Send the say [id], still waiting for its turn to read it, after the
  /// turn instead.
  Future<void> queue(String id) async {
    final say = _take(id);
    if (say != null) await _floor.sayLater(say);
  }

  /// Ask the turn [id] is steering to read the box now rather than at the
  /// next step boundary: what it is blocked on ends, and the box is read.
  /// False where no turn's inbox still holds the say.
  bool now(String id) {
    final turn = _turns.holdingSteer(id);
    return turn != null && turn.steers.preempt();
  }

  /// Take back the say [id] its turn has not read yet, as the composer held
  /// it. Null where the turn already has it.
  Future<Draft?> withdraw(String id) async {
    final say = _take(id);
    if (say == null) return null;
    _withdrawn([say]);
    return draftOf(_repo, _chatId, say);
  }

  /// Remove the say [id] its turn has not read yet, files and all.
  Future<void> remove(String id) async {
    final say = _take(id);
    if (say == null) return;
    _withdrawn([say]);
    await dropFiles(_repo, _chatId, say);
  }

  /// [turn] is over: what was said to it and never read, for the room to
  /// say after it.
  List<Message> close(Turn turn) {
    final unread = turn.steers.close();
    if (unread.isNotEmpty) show();
    return unread;
  }

  /// Show what no turn has read yet. A snapshot taken when a say is offered,
  /// taken back or reported read: a turn empties its inbox before the reply
  /// shows what it took, and the say must not be on neither in between.
  void show() => _view.show(_view.state.copyWith(steering: _turns.steering));

  Message? _take(String id) {
    final say = _turns.withdrawSteer(id);
    if (say != null) show();
    return say;
  }
}

/// [say] as the composer held it: its text and its files, read back from
/// where sending saved them and removed there. A file whose resource has gone
/// is left out.
Future<Draft> draftOf(ChatRepository repo, String chatId, Message say) async {
  final attachments = await Future.wait(
    say.files.map((f) async {
      final bytes = await repo.readResource(chatId, f.resource);
      await repo.deleteResource(chatId, f.resource);
      return bytes == null
          ? null
          : Attachment(
              filename: f.filename,
              mimeType: f.mimeType,
              bytes: bytes,
            );
    }),
  );
  return (text: say.plainText, attachments: attachments.nonNulls.toList());
}

/// Delete the files [say] was sent with, which nothing reads any more.
Future<void> dropFiles(ChatRepository repo, String chatId, Message say) =>
    Future.wait(say.files.map((f) => repo.deleteResource(chatId, f.resource)));
