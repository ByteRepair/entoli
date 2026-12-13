import "package:flutter/foundation.dart" show ValueListenable, ValueNotifier;

import "models.dart";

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

  @override
  ValueListenable<List<RunningSubAgent>> get running => _none;

  @override
  Future<void> stop(String id) async {}
}

/// One conversation's sub-agents at work, as its room reaches them. Held
/// apart from any turn, since one run in the background outlives the turn
/// that started it.
abstract interface class ChatSubAgents {
  /// The ones at work now; one leaves the list when it answers.
  ValueListenable<List<RunningSubAgent>> get running;

  /// Stop sub-agent [id]: a background one reports that it was stopped.
  Future<void> stop(String id);
}

/// What a sub-agent or a sub-session forks from: [conversation] up to and
/// including the message that started the turn. The reply under way is left
/// out — it ends in the very call that forks, which a copy would have to
/// answer — and what the parent found during it is what the prompt is for.
List<Message> forkOf(List<Message> conversation) {
  final asked = conversation.lastIndexWhere((m) => m.role == MessageRole.user);
  return conversation.take(asked + 1).toList();
}
