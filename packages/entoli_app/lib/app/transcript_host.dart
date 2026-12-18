import "dart:typed_data";

import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_riverpod/misc.dart" show ProviderListenable;
import "package:entoli_core/agent/mcp/auth/mcp_sign_in.dart" show McpClient;
import "package:entoli_core/model/agent_face.dart";
import "package:entoli_core/model/cards/mcp_setup.dart";
import "package:entoli_core/model/plan.dart" show PlanSection;
import "package:entoli_core/model/room/room_state.dart" show ChatViewState;
import "package:entoli_core/model/shell_job.dart" show ShellJob;
import "package:entoli_core/model/sub_agents.dart" show RunningSubAgent;
import "package:entoli_core/transcript/activity.dart" show LiveMessage;
import "package:entoli_core/transcript/host.dart";

import "../providers.dart";
import "chat_controller.dart" show chatSubAgentsProvider;
import "devices/chat.dart";
import "devices/device.dart" show Access;
import "settings/mcp_servers.dart" show mcpSetupsProvider;
import "plan.dart" show planProvider;
import "sub_agent_transcript.dart" show subAgentLiveProvider;

/// The conversation's host in the app: this device's controller or a paired
/// device's mirror, the store and the backend.
class AppTranscriptHost implements TranscriptHost {
  AppTranscriptHost(this._ref);

  final Ref _ref;

  @override
  ProviderListenable<ChatViewState> view(String chatId) =>
      chatViewProvider(chatId);

  @override
  ProviderListenable<AsyncValue<List<PlanSection>?>> plan(String chatId) =>
      planProvider(chatId);

  @override
  ProviderListenable<LiveMessage> subAgent(SubAgentCall call) =>
      subAgentLiveProvider(call);

  @override
  ProviderListenable<RunningSubAgent?> runningSubAgent(
    String chatId,
    String id,
  ) => chatViewProvider(chatId).select((v) => v.runningSubAgents[id]);

  @override
  Future<void> stopSubAgent(String chatId, String id) =>
      _ref.read(chatRepositoryProvider).isMirrored(chatId)
      ? _ref.read(syncHubProvider).stopSubAgentRemote(chatId, id)
      : _ref.read(chatSubAgentsProvider(chatId)).stop(id);

  @override
  ProviderListenable<AsyncValue<AgentFace?>> face({
    String? project,
    required String name,
  }) => agentPictureProvider((project: project, name: name));

  @override
  ProviderListenable<AsyncValue<Uint8List?>> resource(
    String chatId,
    String resource,
  ) => _resourceProvider((chatId: chatId, resource: resource));

  @override
  ProviderListenable<AsyncValue<String>> jobLog(String chatId, ShellJob job) =>
      _jobLogProvider((chatId: chatId, job: job));

  @override
  Future<void> stopJob(String chatId, int jobId) =>
      _ref.read(agentBackendProvider).jobsOf(chatId).stop(jobId);

  @override
  String workspaceDir(String chatId, {String? project}) =>
      _ref.read(appConfigProvider).workspaceDir(chatId, project: project);

  @override
  Future<McpSetupState> mcpSetup(String chatId, McpSetup setup) async {
    final chat = _ref.read(deviceChatProvider(chatId));
    if (!chat.runsHere) {
      return _ref.read(chat.access) == Access.full
          ? const McpSetupThere()
          : const McpSetupAway();
    }
    final state = await _ref.read(mcpSetupsProvider).stateOf(chatId, setup);
    // A copy kept offline: a server not here is likely its home device's.
    return state is McpSetupGone && !chat.livesHere
        ? const McpSetupAway()
        : state;
  }

  @override
  Future<bool> saveMcpSetup(
    String chatId,
    McpSetup setup,
    Map<String, String> values,
  ) async {
    if (!_ref.read(deviceChatProvider(chatId)).runsHere) {
      return _ref
          .read(syncHubProvider)
          .setUpMcpRemote(chatId, setup.server, values: values);
    }
    return await _ref
            .read(mcpSetupsProvider)
            .keep(chatId, setup.server, values: values) ??
        (throw const McpSetupError(McpSetupFailure.gone));
  }

  /// A mirror signs in itself, in this device's browser, and hands what it
  /// got to the chat's device.
  @override
  Future<void> signInMcp(String chatId, McpSetup setup) async {
    if (_ref.read(deviceChatProvider(chatId)).runsHere) {
      return _ref.read(mcpSetupsProvider).signIn(chatId, setup.server);
    }
    final url = setup.url;
    if (url == null) throw const McpSetupError(McpSetupFailure.gone);
    final tokens = await _ref
        .read(mcpSignInProvider)
        .signIn(
          url,
          own: setup.clientId == null ? null : McpClient(setup.clientId!),
        );
    await _ref
        .read(syncHubProvider)
        .setUpMcpRemote(chatId, setup.server, tokens: tokens.encode());
  }
}

/// An attachment's bytes. Auto-disposed — held, a scrolled-past image would
/// keep its megabytes for the whole session; a mirror's cache outlives it
/// either way, so re-showing one costs no second fetch.
final _resourceProvider = FutureProvider.autoDispose
    .family<Uint8List?, ({String chatId, String resource})>(
      (ref, of) =>
          ref.watch(deviceChatProvider(of.chatId)).readResource(of.resource),
    );

final _jobLogProvider = StreamProvider.autoDispose
    .family<String, ({String chatId, ShellJob job})>(
      (ref, of) =>
          ref.watch(agentBackendProvider).jobsOf(of.chatId).log(of.job),
    );
