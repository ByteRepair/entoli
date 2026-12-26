import "../agent_backend.dart";
import "../chat_repository.dart";
import "../goal.dart";
import "../models.dart";
import "../plan.dart";

/// A participant that takes turns, in a session the backend keys by the
/// handle.
class Agent {
  Agent(this._repo, this.conversation, this.handle, {this.goal, this.plan});

  final ChatRepository _repo;
  final ConversationRef conversation;
  final String handle;

  /// The room's goal as it stands, read at every stop.
  final GoalReader? goal;

  /// The room's plan as it stands, read at every stop.
  final PlanReader? plan;

  /// Answer [say]; [history] ends before it, [replaces] says the session holds
  /// a thread [say] does not continue, and [mayDecline] allows `end_turn`.
  /// Pre: no other turn of this agent runs in the room.
  /// Post: the stream closes when the turn is over.
  Stream<AgentEvent> take(
    Message say, {
    required List<Message> history,
    required List<ConversationCompaction> compactions,
    bool replaces = false,
    required bool mayDecline,
    SteerInbox? steers,
  }) => _repo.sendPrompt(
    conversation,
    say,
    history: history,
    compactions: compactions,
    replaces: replaces,
    participant: handle,
    mayDecline: mayDecline,
    steers: steers,
    goal: goal,
    plan: plan,
  );

  /// Carry on the turn [history] ends in.
  ///
  /// Pre and post as [take].
  Stream<AgentEvent> carryOn({
    required List<Message> history,
    required List<ConversationCompaction> compactions,
    SteerInbox? steers,
  }) => _repo.resumeTurn(
    conversation,
    history: history,
    compactions: compactions,
    participant: handle,
    steers: steers,
    goal: goal,
    plan: plan,
  );
}
