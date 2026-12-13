import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/answer.dart";
import "package:entoli_core/model/models.dart" show Message;
import "package:entoli_core/model/sub_sessions.dart";
import "package:entoli_core/model/turn_sender.dart";

import "../providers.dart";
import "chat_controller.dart";

/// Sends a turn — a trigger's, a shortcut's — through [ChatController], the
/// same path the user takes — the same path [VoiceController] takes when it speaks into a chat.
/// The controller is the single owner of `isRunning`, the recorder and the
/// event stream, so a turn started headlessly is the one the user sees if
/// they open the chat while it is running, and `interruptLiveTurns` reaches
/// it on the way out of the app.
///
/// For a chat already driving a turn, [send] waits for
/// that turn before speaking, so the `turnDone` it awaits after is its own.
class ChatControllerTurnSender implements TurnSender {
  ChatControllerTurnSender(this._ref);

  final Ref _ref;

  @override
  Future<({TurnOutcome outcome, String snippet})> send(
    String chatId,
    String prompt,
  ) async {
    // Held until the reply is read: the turn ending can let go a chat
    // nobody has open.
    final hold = _ref.listen(chatControllerProvider(chatId), (_, _) {});
    try {
      final controller = _ref.read(chatControllerProvider(chatId).notifier);
      // Not the turn this send will start: whatever is running now. One await
      // covers a fan-out, the way the runner's own completion does.
      final running = controller.turnDone;
      if (running != null) await running;
      await controller.send(prompt);
      final outcome = TurnOutcome.of(await controller.turnDone);
      return (outcome: outcome, snippet: controller.replyText);
    } finally {
      hold.close();
    }
  }
}

/// The sub-sessions' chats through their controllers: what one is told is
/// said in the room the user sees, and its stop is the page's.
class ChatControllerSessionChats implements SessionChats {
  ChatControllerSessionChats(this._container);

  final ProviderContainer _container;

  @override
  Future<Answer> ask(String chatId, Message say) async {
    // Held until answered: the turn ending can let go a chat nobody has open.
    final chat = chatControllerProvider(chatId);
    final hold = _container.listen(chat, (_, _) {});
    try {
      return await _container.read(chat.notifier).ask(say);
    } finally {
      hold.close();
    }
  }

  @override
  Future<bool> stop(String chatId) =>
      _container.read(turnControlProvider).stop(chatId);
}

/// A chat's turn as its page would show it — waiting on an approval or an
/// answer, running, or not — and its stop button, for Shortcuts. Asks the
/// controller where one exists and the backend where none does: reading the
/// notifier of a chat nobody has open would build one, and load a
/// conversation nobody is looking at.
class ChatControllerTurnControl implements TurnControl {
  ChatControllerTurnControl(this._ref);

  final Ref _ref;

  @override
  TurnStatus statusOf(String chatId) {
    final controller = chatControllerProvider(chatId);
    if (_ref.exists(controller)) {
      final state = _ref.read(controller);
      if (state.approvals.values.any((a) => a.isNotEmpty)) {
        return TurnStatus.waitingForApproval;
      }
      if (state.questions.values.any((q) => q.isNotEmpty)) {
        return TurnStatus.waitingForAnswer;
      }
      // The room's word, not the backend's: there a background sub-agent's
      // turn counts as the chat's.
      return state.isRunning ? TurnStatus.running : TurnStatus.idle;
    }
    return _ref.read(agentBackendProvider).runningTurns.value.contains(chatId)
        ? TurnStatus.running
        : TurnStatus.idle;
  }

  @override
  Future<bool> stop(String chatId) async {
    if (statusOf(chatId) == TurnStatus.idle) return false;
    final controller = chatControllerProvider(chatId);
    if (_ref.exists(controller)) {
      await _ref.read(controller.notifier).abort();
    } else {
      await _ref.read(chatRepositoryProvider).abortChat(chatId);
    }
    return true;
  }
}
