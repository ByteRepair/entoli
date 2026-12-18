import "dart:typed_data";

import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_riverpod/misc.dart" show ProviderListenable;

import "../model/agent_face.dart";
import "../model/cards/mcp_setup.dart";
import "../model/plan.dart" show PlanSection;
import "../model/room/room_state.dart" show ChatViewState;
import "../model/shell_job.dart" show ShellJob;
import "../model/sub_agents.dart" show RunningSubAgent;
import "activity.dart" show LiveMessage;

/// One exchange with a sub-agent: the chat, the sub-agent's id — the `task`
/// call that started it — and the call it answered, that `task` or a
/// `send_message` carrying it on.
typedef SubAgentCall = ({String chatId, String agentId, String callId});

/// What drawing a conversation reads about its chat beyond the messages it is
/// handed, and the one thing it does to it. The transcript depends on this
/// and on nothing of the app around it, so it is drawn wherever something
/// can answer: the app binds its controllers, store and backend
/// (`AppTranscriptHost`), the share viewer the chat it unpacked.
abstract interface class TranscriptHost {
  /// The chat as it stands, which a background job and an open detail follow.
  ProviderListenable<ChatViewState> view(String chatId);

  /// The chat's `PLAN.md`, parsed; null where it has none.
  ProviderListenable<AsyncValue<List<PlanSection>?>> plan(String chatId);

  /// Sub-agent [call]'s transcript, as a detail follows it.
  ProviderListenable<LiveMessage> subAgent(SubAgentCall call);

  /// Sub-agent [id] while it is at work in [chatId]; null when it is not.
  ProviderListenable<RunningSubAgent?> runningSubAgent(
    String chatId,
    String id,
  );

  Future<void> stopSubAgent(String chatId, String id);

  /// The face of member [name] in [project]; null where it has none.
  ProviderListenable<AsyncValue<AgentFace?>> face({
    String? project,
    required String name,
  });

  /// The bytes of what was attached as [resource].
  ProviderListenable<AsyncValue<Uint8List?>> resource(
    String chatId,
    String resource,
  );

  /// The end of running [job]'s log as it grows.
  ProviderListenable<AsyncValue<String>> jobLog(String chatId, ShellJob job);

  Future<void> stopJob(String chatId, int jobId);

  /// Where chat [chatId]'s commands ran: a job's whole log is there, and the
  /// viewer's Files open it.
  String workspaceDir(String chatId, {String? project});

  /// What chat [chatId]'s card for [setup] can do now.
  Future<McpSetupState> mcpSetup(String chatId, McpSetup setup);

  /// Keeps [values] as [setup]'s server's secrets on the device the chat
  /// runs on; whether the server then asks for a sign-in.
  Future<bool> saveMcpSetup(
    String chatId,
    McpSetup setup,
    Map<String, String> values,
  );

  /// Signs the user in to [setup]'s server for the device the chat runs on.
  Future<void> signInMcp(String chatId, McpSetup setup);
}

final transcriptHostProvider = Provider<TranscriptHost>(
  (ref) => throw UnimplementedError("bound where the app is assembled"),
);
