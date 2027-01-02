import "dart:async";

import "package:collection/collection.dart";

import "../agent_backend.dart";
import "../chat_repository.dart";
import "../l10n/translation.dart";
import "../log.dart";
import "../models.dart";
import "../prompt_library.dart" show nameOf;
import "loading.dart";
import "rewrites.dart";
import "room_command.dart";
import "room_state.dart" show CompactionFailed, CompactionRefused;
import "room_view.dart";
import "turn.dart";

/// Compacting the conversation, `/compact` or automatic: the result is a marker
/// on the log and no reply. See "Compaction" in
/// `packages/entoli_core/lib/model/projection.md`.
final class Compactions implements RoomCommand {
  Compactions(
    this._view,
    this._repo,
    this._conversation,
    this._rewrites,
    this._loading, {
    required this._lead,
    required this._open,
    required this._hold,
  });

  final RoomView _view;
  final ChatRepository _repo;
  final ConversationRef _conversation;
  final Rewrites _rewrites;
  final Loading _loading;

  /// Whose reading of the conversation is summarized.
  final String Function(Chat chat) _lead;

  final Future<void> Function(Message prompt) _open;

  /// Holds the room's floor while a compaction runs (`Floor.holdWhile`).
  final Future<T> Function<T>(Future<T> Function() work) _hold;

  /// Refused while a turn runs, since a compaction mid-turn rewrites the
  /// session underneath it. The refusal is said as the chat's compaction
  /// failure, where it stays seen after the running reply has text.
  @override
  Future<void> sent(String arguments) async {
    final chat = _view.chat;
    if (chat == null) return;
    if (_view.isRunning) {
      _refuseWhileRunning();
      return;
    }
    await _open(
      _repo.composeUserPrompt(
        "/compact${arguments.isEmpty ? "" : " $arguments"}",
        project: chat.state.project,
      ),
    );
  }

  /// The turn is one status row while the summarizer reads (set in
  /// [_compact]), ending with an empty reply or as a failed turn saying why.
  @override
  bool opened(Turn turn, Message prompt, String arguments) {
    final instructions = arguments.trim();
    unawaited(
      turn.runInstead(() async {
        final failure = await _compact(
          instructions: instructions.isEmpty ? null : instructions,
          stopped: () => turn.isStopped,
        );
        return failure == null
            ? null
            : "The conversation could not be compacted. $failure";
      }),
    );
    return true;
  }

  /// Ask the summarizer, then land the marker; answers why none landed, or null
  /// where one did. [recheck] skips the landing if a turn started meanwhile.
  /// Every compaction the room runs passes here, so here is where it is said
  /// and what is said meanwhile is held.
  Future<String?> _compact({
    required String? instructions,
    bool recheck = false,
    bool Function()? stopped,
    String? viewer,
  }) async {
    final chat = _view.chat;
    if (chat == null) return null;
    _view.compacting(true);
    Future<String?> run() =>
        _summarizeAndLand(chat, instructions, recheck, stopped, viewer);
    try {
      // `/compact` is a turn already, and what is said queues behind it; a
      // hold would outlast a stop, which does not reach the summarizer.
      return await (_view.isRunning ? run() : _hold(run));
    } finally {
      _view.compacting(false);
    }
  }

  Future<String?> _summarizeAndLand(
    Chat chat,
    String? instructions,
    bool recheck,
    bool Function()? stopped,
    String? viewer,
  ) async {
    final outcome = await _summarize(chat, instructions, viewer: viewer);
    if (_view.isClosed || (recheck && _view.isRunning)) return null;
    // A stop does not reach the summarizer: a command stopped meanwhile
    // lands nothing.
    if (stopped?.call() ?? false) return null;
    switch (outcome) {
      case NotCompacted(:final reason):
        if (recheck) {
          _view.compactionFailed(CompactionFailed(Verbatim(reason)));
        }
        return reason;
      case Compacted(:final marker):
        await _rewrites.make(
          (repo) => repo.appendCompaction(_conversation, marker),
        );
        _view.compactionFailed(null);
        return null;
    }
  }

  /// Compact where the last reply's context reached the auto-compact share of
  /// the model's window; [used] overrides the last reply's record.
  Future<void> ifFull({int? used}) async {
    await _loading.done;
    final current = _view.chat;
    if (current == null) return;
    final last = _lastReply(current);
    final author = nameOf(last?.author);
    final reading = used ?? last?.context?.total;
    // Read before the guards: the turn that asks for this is settling still.
    if (reading == null ||
        !await _repo.fillsContext(
          _conversation.chatId,
          reading,
          participant: author,
        )) {
      return;
    }
    final chat = _view.chat;
    if (_view.isClosed || chat == null || _view.isRunning) return;
    // Not twice without a turn below the threshold between: a marker covering
    // the last message whole is the record. One that cut inside a reply leaves
    // what was said after the cut out of its summary, so the turn can end over
    // the line again with it in place.
    final marker = chat.compactions.lastOrNull;
    final newest = chat.messages.lastOrNull;
    if (marker != null &&
        newest != null &&
        marker.upToMessageId == newest.id &&
        (marker.coveredParts == null ||
            marker.coveredParts! >= newest.parts.length)) {
      return;
    }
    await _compact(instructions: null, recheck: true, viewer: author);
  }

  /// Tries a compaction that failed again, at the user's asking: what the
  /// threshold asked for once is not its to refuse now. The failure is thrown
  /// away first, so the chat shows the try; a second failure says its own
  /// reason, and a throw is said the same way.
  Future<void> retry() async {
    await _loading.done;
    final chat = _view.chat;
    if (chat == null) return;
    if (_view.isRunning) {
      _refuseWhileRunning();
      return;
    }
    _view.compactionFailed(null);
    final last = _lastReply(chat);
    try {
      await _compact(
        instructions: null,
        recheck: true,
        viewer: nameOf(last?.author),
      );
    } catch (e) {
      logFailure(
        "compact",
        "compact retry failed for ${_conversation.chatId}",
        e,
      );
      _view.compactionFailed(CompactionFailed(Verbatim(_failureLine(e))));
    }
  }

  Future<CompactOutcome> _summarize(
    Chat chat,
    String? instructions, {
    String? viewer,
  }) async {
    try {
      return await _repo.compact(
        _conversation,
        history: chat.messages,
        compactions: chat.compactions,
        instructions: instructions,
        viewer: viewer ?? _lead(chat),
      );
    } catch (e) {
      logFailure("compact", "compact failed for ${_conversation.chatId}", e);
      return NotCompacted(_failureLine(e));
    }
  }

  /// Refused, and said, while a turn runs: a compaction mid-turn rewrites the
  /// session underneath it.
  void _refuseWhileRunning() => _view.compactionFailed(
    CompactionRefused(Phrase((tr) => tr.transcript.waitBeforeCompacting)),
  );

  /// The reply whose context a compaction is measured from.
  static Message? _lastReply(Chat chat) =>
      chat.messages.lastWhereOrNull((m) => m.role == MessageRole.assistant);

  /// A failure as the chat says it: one line, the summary's budget being
  /// already spent.
  static String _failureLine(Object e) =>
      "Compacting failed: ${"$e".split("\n").first}";
}
