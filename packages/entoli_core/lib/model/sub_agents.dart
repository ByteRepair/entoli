import "package:flutter/foundation.dart" show ValueListenable;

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
}

/// One chat's sub-agents at work, as the room reaches them. Held by the
/// backend rather than by a turn, since one run in the background outlives
/// the turn that started it.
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
