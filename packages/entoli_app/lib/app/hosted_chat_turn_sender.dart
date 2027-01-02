import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/answer.dart";
import "package:entoli_core/model/models.dart" show Message, MessageParts;
import "package:entoli_core/model/sub_sessions.dart";
import "package:entoli_core/model/turn_sender.dart";

import "../providers.dart";
import "devices/chat.dart";
import "hosted_chat.dart";

/// Sends a turn — a trigger's, a shortcut's — through its [HostedChat], the
/// same path the user takes. The host is the single owner of
/// `isRunning`, the recorder and the event stream, so a turn started
/// headlessly is the one the user sees if they open the chat while it runs.
///
/// For a chat already driving a turn, [send] waits for that turn before
/// speaking, so the `turnDone` it awaits after is its own.
class HostedChatTurnSender implements TurnSender {
  HostedChatTurnSender(this._ref);

  final Ref _ref;

  @override
  Future<({TurnOutcome outcome, String snippet})> send(
    String chatId,
    String prompt,
  ) async {
    // Held until the reply is read: the turn ending can let go a chat
    // nobody has open.
    final chat = _ref.read(heldChatProvider(chatId));
    final hold = _ref.listen(chat.view, (_, _) {});
    try {
      final hosted = chat.hosted;
      // Not the turn this send will start: whatever is running now. One await
      // covers a fan-out, the way the runner's own completion does.
      final running = hosted.turnDone;
      if (running != null) await running;
      // Its own say's answer: queued behind a compaction, other says may open
      // their turns first.
      final answer = await hosted.sendAnswered(prompt);
      if (answer != null) {
        final said = await answer;
        return (
          outcome: TurnOutcome.of(said.end),
          snippet: said.reply?.plainText ?? "",
        );
      }
      final outcome = TurnOutcome.of(await hosted.turnDone);
      return (outcome: outcome, snippet: hosted.replyText);
    } finally {
      hold.close();
    }
  }
}

/// The sub-sessions' chats through their hosts: what one is told is
/// said in the room the user sees, and its stop is the page's.
class HostedChatSessionChats implements SessionChats {
  HostedChatSessionChats(this._container);

  final ProviderContainer _container;

  @override
  Future<Answer> ask(String chatId, Message say) async {
    // Held until answered: the turn ending can let go a chat nobody has open.
    final chat = _container.read(heldChatProvider(chatId));
    final hold = _container.listen(chat.view, (_, _) {});
    try {
      return await chat.hosted.ask(say);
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
/// host where one exists, and where none does it is idle: reading the
/// view of a chat nobody has open would open one, and load a
/// conversation nobody is looking at.
class HostedChatTurnControl implements TurnControl {
  HostedChatTurnControl(this._ref);

  final Ref _ref;

  @override
  TurnStatus statusOf(String chatId) {
    final chat = _ref.read(heldChatProvider(chatId));
    if (chat.isOpen) {
      final state = _ref.read(chat.view);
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
    // A chat's turn runs only under its host: what the backend may
    // still have running in it is its sub-agents', which are not the chat's
    // turn to stop.
    return TurnStatus.idle;
  }

  @override
  Future<bool> stop(String chatId) async {
    if (statusOf(chatId) == TurnStatus.idle) return false;
    await _ref.read(heldChatProvider(chatId)).hosted.abort();
    return true;
  }
}
