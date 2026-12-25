import "package:flutter/foundation.dart" show ValueListenable, ValueNotifier;

import "package:collection/collection.dart";

import "chat_log.dart" show ChatRecord, recordsOf;
import "models.dart";
import "turn_action.dart" show CallControls;

/// A sub-agent at work in a chat: a `task`'s, or one a `send_message`
/// carried on. Its [id] is the `task` call that first started it, which also
/// names its transcript; [callId] is the call it is answering now.
class RunningSubAgent {
  const RunningSubAgent({
    required this.id,
    required this.callId,
    required this.agent,
    required this.prompt,
    this.background = false,
  });

  final String id;
  final String callId;

  /// The `@agent` it runs as, sigil off.
  final String agent;

  /// What it was asked this time: the task, or the message carrying it on.
  final String prompt;

  /// Its call has been answered already, and its report wakes the agent.
  final bool background;

  /// What a paired device is sent of it, in the turn's state.
  Map<String, dynamic> toJson() => {
    "id": id,
    "callId": callId,
    "agent": agent,
    "prompt": prompt,
    "background": background,
  };

  factory RunningSubAgent.fromJson(Map<String, dynamic> json) =>
      RunningSubAgent(
        id: json["id"] as String,
        callId: json["callId"] as String,
        agent: json["agent"] as String,
        prompt: json["prompt"] as String? ?? "",
        background: json["background"] as bool? ?? false,
      );

  @override
  bool operator ==(Object other) =>
      other is RunningSubAgent &&
      other.id == id &&
      other.callId == callId &&
      other.agent == agent &&
      other.prompt == prompt &&
      other.background == background;

  @override
  int get hashCode => Object.hash(id, callId, agent, prompt, background);
}

/// No sub-agents, nothing to stop: a mirror's, or a chat with none bound.
class NoSubAgents implements ChatSubAgents {
  const NoSubAgents();

  static final _none = ValueNotifier<List<RunningSubAgent>>(const []);
  static final _noApprovals = ValueNotifier<List<ToolApproval>>(const []);

  @override
  ValueListenable<List<RunningSubAgent>> get running => _none;

  @override
  ValueListenable<List<ToolApproval>> get approvals => _noApprovals;

  @override
  Future<void> stop(String id) async {}

  @override
  Future<void> interrupting(Future<void> Function() stop) => stop();

  @override
  Future<void> carryOnBackground(List<Message> conversation) async {}

  @override
  Future<bool> respondApproval(
    String id,
    ApprovalResponse response, {
    ToolApproval? approval,
  }) async => false;

  @override
  CallControls? actionOf(String callId) => null;
}

/// One conversation's sub-agents at work, as its room reaches them. Held
/// apart from any turn, since one run in the background outlives the turn
/// that started it.
abstract interface class ChatSubAgents {
  /// The ones at work now; one leaves the list when it answers.
  ValueListenable<List<RunningSubAgent>> get running;

  /// Stop sub-agent [id]: a background one reports that it was stopped.
  Future<void> stop(String id);

  /// Run [stop], its turn's, interrupting rather than stopping the ones the
  /// turn waits on, their calls left open to carry on; the background ones
  /// work on.
  Future<void> interrupting(Future<void> Function() stop);

  /// Carry on the ones a chat with [conversation] had working in the
  /// background when the app went.
  Future<void> carryOnBackground(List<Message> conversation);

  /// What its sub-agents, at any depth, wait for the user to approve: a
  /// chat's banner asks for them, as for its own agent.
  ValueListenable<List<ToolApproval>> get approvals;

  /// Answer approval [id] where one of its sub-agents asked it; false where
  /// none did.
  Future<bool> respondApproval(
    String id,
    ApprovalResponse response, {
    ToolApproval? approval,
  });

  /// What the user may do to the call [callId] a sub-agent is answering, while
  /// it works: stop it, or leave it running in the background. Null where
  /// nothing of that call is working.
  CallControls? actionOf(String callId);
}

/// A turn's conversation as it read it, and where that is summarized: what
/// a fork is copied from, in memory rather than off the log, which a say
/// queued during the turn has already moved on.
typedef ForkSource = ({
  List<Message> conversation,
  List<ConversationCompaction> compactions,
});

/// What a sub-agent or a sub-session forks from: [conversation] up to and
/// including the message that started the turn. The reply under way is left
/// out — it ends in the very call that forks, which a copy would have to
/// answer — and what the parent found during it is what the prompt is for.
List<Message> forkOf(List<Message> conversation) {
  final asked = conversation.lastIndexWhere((m) => m.role == MessageRole.user);
  return conversation.take(asked + 1).toList();
}

/// [copied], a [forkOf] a conversation, as the records its copy starts from:
/// with the last of [compactions] whose boundary it holds, so the copy is
/// read as short as the conversation it came from.
List<ChatRecord> forkRecords(
  List<Message> copied,
  List<ConversationCompaction> compactions,
) {
  final held = {for (final m in copied) m.id};
  final summary = compactions.lastWhereOrNull(
    (c) => held.contains(c.upToMessageId),
  );
  return [
    ...recordsOf(copied),
    if (summary != null) ChatRecord.compactionOf(summary),
  ];
}
