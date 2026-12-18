import "dart:typed_data";

import "package:entoli_core/transcript/activity.dart" show LiveMessage;
import "package:entoli_core/transcript/host.dart";
import "package:entoli_core/model/config.dart";
import "package:entoli_core/model/agent_face.dart";
import "package:entoli_core/model/cards/mcp_setup.dart";
import "package:entoli_core/model/sub_agent_log.dart" show exchangeIn;
import "package:entoli_core/model/sub_agents.dart" show RunningSubAgent;
import "package:entoli_core/model/chat_store.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/plan.dart";
import "package:entoli_core/model/room/room_state.dart" show ChatViewState;
import "package:entoli_core/model/shell_job.dart" show ShellJob;
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_riverpod/misc.dart" show ProviderListenable;

/// A shared chat as the transcript's host: the one chat the link unpacked,
/// read from its store and never running. It carries no agent pictures, and
/// a job in it ended where it was shared.
class SharedChatHost implements TranscriptHost {
  SharedChatHost(this.chat, {required this.store, required this.config})
    : _view = Provider((_) => ChatViewState(chat: chat));

  final Chat chat;
  final ChatStore store;
  final AppConfig config;

  final Provider<ChatViewState> _view;

  late final _plan = FutureProvider<List<PlanSection>?>((ref) async {
    final sections = planSectionsFrom(await store.readPlan(chat.state.id));
    return sections.isEmpty ? null : sections;
  });

  late final _subAgent = FutureProvider.family<Message?, SubAgentCall>(
    (ref, call) async => exchangeIn(
      await store.readSubAgentRecords(chat.state.id, call.agentId),
      call.callId,
    ).message,
  );

  late final _resource = FutureProvider.family<Uint8List?, String>(
    (ref, resource) => store.readResource(chat.state.id, resource),
  );

  late final _subAgentLive = Provider.family<LiveMessage, SubAgentCall>(
    (ref, call) => (
      message: ref.watch(_subAgent(call)).value,
      shellOutput: null,
      running: false,
    ),
  );

  static final _noFace = Provider<AsyncValue<AgentFace?>>(
    (_) => const AsyncData(null),
  );

  static final _noSubAgent = Provider<RunningSubAgent?>((_) => null);

  static final _noLog = Provider<AsyncValue<String>>(
    (_) => const AsyncData(""),
  );

  @override
  ProviderListenable<ChatViewState> view(String chatId) => _view;

  @override
  ProviderListenable<AsyncValue<List<PlanSection>?>> plan(String chatId) =>
      _plan;

  @override
  ProviderListenable<LiveMessage> subAgent(SubAgentCall call) =>
      _subAgentLive(call);

  /// Nothing runs in a chat that was shared.
  @override
  ProviderListenable<RunningSubAgent?> runningSubAgent(
    String chatId,
    String id,
  ) => _noSubAgent;

  @override
  Future<void> stopSubAgent(String chatId, String id) async {}

  @override
  ProviderListenable<AsyncValue<AgentFace?>> face({
    String? project,
    required String name,
  }) => _noFace;

  @override
  ProviderListenable<AsyncValue<Uint8List?>> resource(
    String chatId,
    String resource,
  ) => _resource(resource);

  @override
  ProviderListenable<AsyncValue<String>> jobLog(String chatId, ShellJob job) =>
      _noLog;

  @override
  Future<void> stopJob(String chatId, int jobId) async {}

  /// A shared chat's servers are its owner's.
  @override
  Future<McpSetupState> mcpSetup(String chatId, McpSetup setup) async =>
      const McpSetupAway();

  @override
  Future<bool> saveMcpSetup(
    String chatId,
    McpSetup setup,
    Map<String, String> values,
  ) => throw UnsupportedError("A shared chat sets nothing up.");

  @override
  Future<void> signInMcp(String chatId, McpSetup setup) =>
      throw UnsupportedError("A shared chat sets nothing up.");

  @override
  String workspaceDir(String chatId, {String? project}) =>
      config.workspaceDir(chatId, project: project);
}
