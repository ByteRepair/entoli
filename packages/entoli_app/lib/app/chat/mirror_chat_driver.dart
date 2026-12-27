import "dart:async";

import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/reaction.dart";
import "package:entoli_core/model/wired_skill.dart" show isCommand;
import "package:entoli_core/transcript/translation.dart";
import "package:entoli_core/transcript/turn_driver.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../data/sync/sync_hub.dart";
import "../../providers.dart";
import "../../core/l10n/translation.dart";

/// The commands of a chat mirrored from a paired device: everything it is told
/// is sent to the chat's home device. No state — [MirrorChatSource] holds
/// that.
class MirrorChatDriver implements TurnDriver {
  MirrorChatDriver(this._ref, this.chatId);

  final Ref _ref;
  final String chatId;

  SyncHub get _hub => _ref.read(syncHubProvider);

  /// Throws [Undelivered] where it did not arrive: the composer has already
  /// cleared, so the page says so.
  @override
  Future<void> send(
    String text, {
    List<Attachment> attachments = const [],
    bool queue = false,
  }) async {
    final reply = await _hub.sendRemotePrompt(
      chatId,
      text,
      attachments: attachments,
      queue: queue,
    );
    if (reply == null || !reply.ok) {
      throw Undelivered(
        _ref.read(translationProvider).chat.theMessageDidNotReach,
      );
    }
  }

  /// A say waiting for its turn is the home device's view state, which no
  /// mirror is sent, so there is none here to act on.
  @override
  Future<void> queueSteer(String id) async {}

  @override
  Future<bool> steerQueued(String id) async => false;

  @override
  bool steerNow(String id) {
    if (!_hub.isChatOnline(chatId)) return false;
    unawaited(_hub.steerNowRemote(chatId, id));
    return true;
  }

  @override
  Future<Draft?> withdrawSay(String id) async => null;

  @override
  Future<void> removeSay(String id) async {}

  /// Who is speaking is the home device's to judge, so anything but a command
  /// is offered both ways and it decides.
  @override
  bool steers(String text) => !isCommand(text);

  /// The waiting says are the home device's own: this end can ask for one to
  /// be read now, and nothing else.
  @override
  bool get waitingEditable => false;

  @override
  Future<void> resume() => _hub.resumeRemote(chatId);

  @override
  Future<void> abort() => _hub.abortRemote(chatId);

  @override
  bool get rulesWritable => false;

  @override
  Future<void> respondApproval(
    String approvalId,
    ApprovalResponse r, {
    ToolApproval? approval,
  }) => _hub.respondRemoteApproval(
    chatId,
    approvalId,
    r == ApprovalResponse.allow ||
        r == ApprovalResponse.alwaysAllowChat ||
        r == ApprovalResponse.alwaysAllowProject,
  );

  @override
  Future<void> answerQuestions(String requestId, List<String?> answers) =>
      _hub.answerRemoteQuestions(chatId, requestId, answers);

  @override
  Future<void> editAndResend(String messageId, String text) =>
      _hub.editRemote(chatId, messageId, text);

  @override
  Future<void> regenerate(String messageId) =>
      _hub.regenerateRemote(chatId, messageId);

  @override
  Future<void> react(String messageId, Reaction reaction) =>
      _hub.reactRemote(chatId, messageId, reaction.emoji);

  @override
  Future<void> setCardState(String callId, Map<String, dynamic>? state) =>
      _hub.cardStateRemote(chatId, callId, state);

  @override
  Future<void> stepThread(String messageId, int step) =>
      _hub.stepThreadRemote(chatId, messageId, step);

  @override
  Future<void> deleteThread(String messageId) =>
      _hub.deleteThreadRemote(chatId, messageId);
}

/// [message] is said to the user.
class Undelivered implements Exception {
  const Undelivered(this.message);

  final String message;

  @override
  String toString() => message;
}
