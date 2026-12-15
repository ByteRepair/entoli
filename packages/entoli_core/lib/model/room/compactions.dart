import "dart:async";

import "package:collection/collection.dart";

import "../agent_backend.dart";
import "../chat_repository.dart";
import "../l10n/translation.dart";
import "../log.dart";
import "../models.dart";
import "loading.dart";
import "rewrites.dart";
import "room_command.dart";
import "room_view.dart";
import "turn.dart";

/// Compacting the conversation: `/compact`, whose turn is the summarizer
/// rather than a participant, and the automatic one between turns. Either
/// way the result is a marker on the log and no reply. See "Compaction" in
/// `packages/entoli_core/lib/model/AGENTS.md`.
final class Compactions implements RoomCommand {
  Compactions(
    this._view,
    this._repo,
    this._conversation,
    this._rewrites,
    this._loading, {
    required this._lead,
    required this._open,
  });

  final RoomView _view;
  final ChatRepository _repo;
  final ConversationRef _conversation;
  final Rewrites _rewrites;
  final Loading _loading;

  /// Whose reading of the conversation is summarized.
  final String Function(Chat chat) _lead;

  /// Open a turn on [prompt].
  final Future<void> Function(Message prompt) _open;

  /// Refused while a turn runs rather than queued: a compaction mid-turn is
  /// the session that turn is rewriting underneath it. Otherwise the ask goes
  /// on the log like anything said, and its turn is [opened].
  @override
  Future<void> sent(String arguments) async {
    final chat = _view.chat;
    if (chat == null) return;
    if (_view.isRunning) {
      return _view.status(englishWords.transcript.waitBeforeCompacting);
    }
    await _open(
      _repo.composeUserPrompt(
        "/compact${arguments.isEmpty ? "" : " $arguments"}",
        project: chat.state.project,
      ),
    );
  }

  /// The turn is one status row while the summarizer reads: a spinner that
  /// cannot be told apart from a hang is the row that says nothing. It ends
  /// with an empty reply, the divider being its whole trace — or, where no
  /// marker landed, as a turn that failed, saying why.
  @override
  bool opened(Turn turn, Message prompt, String arguments) {
    _view.status(englishWords.transcript.compactingTheConversation);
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

  /// Ask the summarizer, then land the marker. Answers why none landed, or
  /// null where one did.
  ///
  /// [recheck] is the automatic path's answer to the minutes the summarizer
  /// takes: the room is settled when it starts and may not be when it ends,
  /// and landing would rewrite the session under a turn that started
  /// meanwhile. So the landing is skipped whole — null, and no failure — and
  /// the next settle may try again. Its failures have no turn to be said on,
  /// and go to `ChatViewState.compactFailure`.
  Future<String?> _compact({
    required String? instructions,
    bool recheck = false,
    bool Function()? stopped,
  }) async {
    final chat = _view.chat;
    if (chat == null) return null;
    final outcome = await _summarize(chat, instructions);
    if (_view.isClosed || (recheck && _view.isRunning)) return null;
    // A stop does not reach the summarizer: a command stopped meanwhile
    // lands nothing.
    if (stopped?.call() ?? false) return null;
    switch (outcome) {
      case NotCompacted(:final reason):
        if (recheck) _view.show(_view.state.copyWith(compactFailure: reason));
        return reason;
      case Compacted(:final marker):
        await _rewrites.make(
          (repo) => repo.appendCompaction(_conversation, marker),
        );
        _view.show(_view.state.copyWith(clearCompactFailure: true));
        return null;
    }
  }

  /// Compact where the last reply's context reached the auto-compact share
  /// of the model's window. [used] is the context the last request held,
  /// where the caller knows it better than the last reply's record does.
  Future<void> ifFull({int? used}) async {
    await _loading.done;
    final reading =
        used ??
        _view.chat?.messages
            .lastWhereOrNull((m) => m.role == MessageRole.assistant)
            ?.context
            ?.total;
    // Read before the guards: the turn that asks for this is settling still.
    if (reading == null ||
        !await _repo.fillsContext(_conversation.chatId, reading)) {
      return;
    }
    final chat = _view.chat;
    if (_view.isClosed || chat == null || _view.isRunning) return;
    // Not twice without a turn below the threshold between: a marker covering
    // the last thing said is the record, which a failed attempt leaves unset.
    if (chat.compactions.lastOrNull?.upToMessageId ==
        chat.messages.lastOrNull?.id) {
      return;
    }
    await _compact(instructions: null, recheck: true);
  }

  Future<CompactOutcome> _summarize(Chat chat, String? instructions) async {
    try {
      return await _repo.compact(
        _conversation,
        history: chat.messages,
        compactions: chat.compactions,
        instructions: instructions,
        viewer: _lead(chat),
      );
    } catch (e) {
      logFailure("compact", "compact failed for ${_conversation.chatId}", e);
      return NotCompacted("Compacting failed: ${"$e".split("\n").first}");
    }
  }
}
