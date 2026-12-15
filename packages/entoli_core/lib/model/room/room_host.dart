import "../agent_backend.dart" show ConversationRef;
import "../agent_definition.dart" show athena;
import "../background_report.dart";
import "../chat_log.dart" show TurnEnd;
import "../models.dart" show Chat;
import "../project_settings.dart" show OmadaOrdering, defaultOmadaOrdering;
import "../prompt_library.dart" show PromptLibrary;
import "../sub_agents.dart";
import "room_state.dart";
import "roster.dart";
import "turn.dart";

/// The settings a room runs by, each read fresh at its use, so an edit
/// reaches the next dispatch or the next failure rather than the next launch.
abstract interface class RoomSettings {
  /// Who [project]'s room can address.
  Roster roster(String? project);

  OmadaOrdering ordering(String? project);

  /// How many agent-to-agent waves a round may run.
  int maxGenerations(String? project);

  /// What a retryable failure gets.
  RetryPolicy get retry;
}

/// A room of one: [lead] answers everything said in it, so nobody hands off,
/// and a failed turn is a result whoever asked can redo rather than one the
/// room tries again. A sub-agent's room.
class SoloSettings implements RoomSettings {
  const SoloSettings(this._library, {this.lead = athena});

  final PromptLibrary Function(String? project) _library;
  final String lead;

  @override
  Roster roster(String? project) =>
      Roster(omada: false, library: _library(project), lead: lead);

  @override
  OmadaOrdering ordering(String? project) => defaultOmadaOrdering;

  @override
  int maxGenerations(String? project) => 0;

  @override
  RetryPolicy get retry => const RetryPolicy.none();
}

/// Whoever holds a room: where its state goes, what it is told as turns come
/// and go, and the conversations around it. The services that are not the
/// room's own hang off what it is told — naming the chat, saying a failure
/// out loud, compacting a grown session.
abstract interface class RoomHost {
  RoomSettings get settings;

  /// The room's state changed; [state] is the whole of it.
  void stateChanged(ChatViewState state);

  /// The chat's first prompt was said. Nothing waits on the answer.
  void firstSaid(String text);

  /// A turn has truly ended — awaited before the room settles.
  Future<void> turnEnded(TurnEnd? reason, String errorLine);

  /// A turn ended `done` and the room has dispatched what was said meanwhile.
  /// Nothing waits on the answer.
  void settledDone();

  /// The sub-agents this room's conversation started, at work.
  ChatSubAgents get subAgents;

  /// Post [report] to [to], opening its room where it is a chat the report
  /// wakes; nothing where [to]'s chat is gone.
  void report(ConversationRef to, BackgroundReport report);
}

extension RosterOfChat on RoomSettings {
  /// Who is in [chat]'s room.
  Roster rosterOf(Chat chat) => roster(chat.state.project);
}
