import "dart:async";

import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/chat_meta.dart";
import "package:entoli_core/model/chat_repository.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/reaction.dart";
import "package:entoli_core/model/room/room_state.dart";
import "package:entoli_core/model/turn_action.dart" show CallControls;
import "package:entoli_core/model/project.dart" show localProject;
import "package:entoli_core/model/project_settings.dart";
import "package:entoli_core/model/prompt_library.dart";
import "package:entoli_core/model/sync/protocol.dart";
import "package:entoli_core/agent/memory/store.dart";
import "package:entoli_core/agent/mcp/auth/mcp_tokens.dart" show McpTokens;

import "../data/sync/sync_hub.dart";
import "../providers.dart";
import "devices/device.dart";
import "devices/project.dart";
import "selection.dart";
import "settings/confinement.dart";
import "settings/mcp_servers.dart" show mcpSetupsProvider;
import "devices/chat.dart";
import "hosted_chat.dart";

/// This device's end of a chat somebody else is watching or driving.
///
/// Nothing about a turn moves: a prompt typed on a mirror is run *here*, by
/// the same [HostedChat] a locally typed one goes through, against the same
/// model and the same workspace.
///
/// It holds one controller open per watched chat, which is what makes a turn
/// visible at the other end at all — whether one is running, what it is
/// waiting to be allowed, what it is waiting to be told; none of that is in
/// `conv.jsonl`, so nothing else would carry it.
///
/// Read once for its effect, like `TurnKeepAlive`: it registers itself on the
/// hub in its constructor and nothing ever asks it anything.
class RemoteTurnDriver implements RemoteTurns {
  RemoteTurnDriver(this._ref, this._hub) {
    _hub.remoteTurns = this;
    _hub.servedChats.addListener(_served);
    _served();
    _hub.servedProjects.addListener(_servedProjects);
    _servedProjects();
    // Every open project inherits from these, and is enforced by the
    // driver picked.
    _app = _ref.listen<AppSettings>(
      appSettingsProvider,
      (_, _) => _publishProjects(),
    );
    _sandbox = _ref.listen<bool>(
      sandboxSupportedProvider,
      (_, _) => _publishProjects(),
    );
  }

  late final ProviderSubscription<AppSettings> _app;
  late final ProviderSubscription<bool> _sandbox;

  void _publishProjects() {
    for (final project in _projects.keys) {
      _hub.publishProject(project);
    }
  }

  final _projects = <String?, List<ProviderSubscription<Object>>>{};

  void _servedProjects() {
    final served = _hub.servedProjects.value;
    for (final project in _projects.keys.toList()) {
      if (served.contains(project)) continue;
      for (final subscription in _projects.remove(project)!) {
        subscription.close();
      }
    }
    for (final project in served) {
      _projects.putIfAbsent(
        project,
        () => [
          _ref.listen<ProjectSettings>(
            projectSettingsProvider(project),
            (_, _) => _hub.publishProject(project),
          ),
          _ref.listen<PromptLibrary>(
            promptLibraryProvider(project),
            (_, _) => _hub.publishPrompts(project),
          ),
        ],
      );
    }
  }

  final Ref _ref;
  final SyncHub _hub;
  final _watching = <String, ProviderSubscription<ChatViewState>>{};

  /// What was last sent for each chat: `ChatViewState` has no `==` and is
  /// replaced on every flush of a streaming reply — tens of times a second —
  /// while none of what this message carries changes between them.
  final _published = <String, String>{};

  HeldChat _chat(String chatId) => _ref.read(heldChatProvider(chatId));

  HostedChat _of(String chatId) => _chat(chatId).hosted;

  /// The controller is held by the subscription rather than by the page: a
  /// mirror can be reading a chat this device has nothing on screen for.
  void _served() {
    final served = _hub.servedChats.value;
    for (final chatId in _watching.keys.toList()) {
      if (served.contains(chatId)) continue;
      _watching.remove(chatId)?.close();
      _published.remove(chatId);
    }
    for (final chatId in served) {
      _watching.putIfAbsent(
        chatId,
        () => _ref.listen<ChatViewState>(
          _chat(chatId).view,
          (_, view) => _publish(chatId, view),
          fireImmediately: true,
        ),
      );
    }
  }

  void _publish(String chatId, ChatViewState view) {
    final approvals = [for (final list in view.approvals.values) ...list];
    final asks = [for (final asked in view.questions.values) ...asked];
    final signature = [
      view.isRunning,
      view.status,
      view.retry,
      [for (final a in approvals) a.id],
      [for (final a in asks) a.id],
      [for (final a in view.runningSubAgents.values) "${a.id}:${a.callId}"],
      [for (final say in view.steering) "${say.id}:${say.plainText}"],
      [
        for (final job in view.runningJobs.values)
          if (job.blocking) job.callId,
      ],
    ].join("\u0000");
    if (_published[chatId] == signature) return;
    _published[chatId] = signature;
    _hub.publishTurn(
      chatId,
      running: view.isRunning,
      approvals: approvals,
      asks: [
        for (final asked in asks)
          SyncAsk(id: asked.id, argumentsJson: asked.argumentsJson),
      ],
      status: view.status,
      retry: view.retry,
      subAgents: view.runningSubAgents.values.toList(),
      steering: [
        for (final say in view.steering)
          SyncSteering(id: say.id, text: say.plainText),
      ],
      calls: [
        for (final job in view.runningJobs.values)
          if (job.blocking) job.callId,
      ],
    );
  }

  @override
  void prompt(
    String chatId,
    String text, {
    List<Attachment> attachments = const [],
    bool queue = false,
  }) => _of(chatId).send(text, attachments: attachments, queue: queue);

  @override
  void resume(String chatId) => _of(chatId).resume();

  @override
  void abort(String chatId) => _of(chatId).abort();

  @override
  void stopCall(String chatId, String callId) =>
      unawaited(_actionOf(chatId, callId)?.stop());

  @override
  void backgroundCall(String chatId, String callId) =>
      unawaited(_actionOf(chatId, callId)?.background());

  @override
  void steerNow(String chatId, String messageId) =>
      _of(chatId).steerNow(messageId);

  /// What the chat's call [callId] can be done to, as the chat's room holds
  /// it: a command running in its turn, or a sub-agent answering it.
  CallControls? _actionOf(String chatId, String callId) =>
      _ref.read(_chat(chatId).view).actions[callId];

  @override
  void approve(String chatId, String approvalId, bool allow) =>
      _of(chatId).respondApproval(
        approvalId,
        allow ? ApprovalResponse.allow : ApprovalResponse.deny,
      );

  @override
  void answer(String chatId, String requestId, List<String?> answers) =>
      _of(chatId).answerQuestions(requestId, answers);

  @override
  void editResend(String chatId, String messageId, String text) =>
      _of(chatId).editAndResend(messageId, text);

  @override
  void regenerate(String chatId, String messageId) =>
      _of(chatId).regenerate(messageId);

  /// An emoji this build does not offer is a newer peer's: not one to send.
  @override
  void react(String chatId, String messageId, String emoji) {
    final reaction = Reaction.of(emoji);
    if (reaction != null) _of(chatId).react(messageId, reaction);
  }

  @override
  Future<bool?> setUpMcp(
    String chatId,
    String server, {
    Map<String, String> values = const {},
    String? tokens,
  }) => _ref
      .read(mcpSetupsProvider)
      .keep(chatId, server, values: values, tokens: McpTokens.decode(tokens));

  @override
  void setCardState(
    String chatId,
    String callId,
    Map<String, dynamic>? state,
  ) => _of(chatId).setCardState(callId, state);

  @override
  void stepThread(String chatId, String messageId, int step) =>
      _of(chatId).stepThread(messageId, step);

  @override
  void deleteThread(String chatId, String messageId) =>
      _of(chatId).deleteThread(messageId);

  ChatRepository get _repo => _ref.read(chatRepositoryProvider);

  // The hub has checked each of these is one of this device's chats.

  /// The controller to tell, where there is one: building it would load a
  /// conversation nobody is looking at — a rename from a paired sidebar.
  HostedChat? _openOf(String chatId) => _chat(chatId).openHosted;

  @override
  Future<void> saveState(
    String chatId,
    ChatState state, {
    required bool reanchor,
  }) async {
    final written = await _repo.saveState(state, reanchor: reanchor);
    _openOf(chatId)?.applyState(written);
    _ref.invalidate(chatListProvider);
  }

  @override
  Future<void> saveMeta(String chatId, ChatMeta meta) =>
      _repo.saveMeta(chatId, meta);

  @override
  Future<void> retitle(String chatId, String title) async {
    await _repo.retitle(chatId, title);
    _openOf(chatId)?.applyTitle(title);
    _ref.invalidate(chatListProvider);
  }

  @override
  Future<void> delete(String chatId) async {
    if (_ref.read(selectedChatIdProvider) == chatId) {
      _ref.read(selectedChatIdProvider.notifier).select(null);
    }
    await _repo.deleteChat(chatId);
    _ref.invalidate(chatListProvider);
  }

  /// Its sub-agents' turns count: they write under the chat, which a copy
  /// taken meanwhile would tear.
  @override
  bool isBusy(String chatId) =>
      _ref.read(agentBackendProvider).runningTurns.value.contains(chatId) ||
      _chat(chatId).isRunning;

  @override
  Future<void> idle(String chatId) async {
    if (!isBusy(chatId)) return;
    final idle = Completer<void>();
    void check() {
      if (!isBusy(chatId) && !idle.isCompleted) idle.complete();
    }

    final turns = _ref.read(agentBackendProvider).runningTurns
      ..addListener(check);
    // A room settles after its turn has left the backend's.
    final chat = _chat(chatId);
    final room = chat.isOpen ? _ref.listen(chat.view, (_, _) => check()) : null;
    await idle.future;
    turns.removeListener(check);
    room?.close();
  }

  @override
  Future<void> reload(String chatId) async {
    _ref.invalidate(chatListProvider);
    // A room disposed of in the middle of a turn loses it.
    await idle(chatId);
    _chat(chatId).reload();
  }

  @override
  Future<String> startChat(String? project, {ChatMeta? meta}) async {
    final chat = await _repo.createChat(project: project, meta: meta);
    _ref.invalidate(chatListProvider);
    return chat.state.id;
  }

  @override
  ProjectSettings projectSettings(String? project) =>
      _ref.read(_project(project).settings);

  @override
  AppSettings get appSettings => _ref.read(appSettingsProvider);

  @override
  bool get sandboxed => _ref.read(sandboxSupportedProvider);

  @override
  Future<void> writeProject(String? project, ProjectSettings settings) =>
      _ref.read(_project(project).settings.notifier).replace(settings);

  @override
  Future<void> createProject(String name) async {
    await _ref.read(deviceProvider(null)).createProject(name);
  }

  /// The user was asked on the device they deleted it from.
  @override
  Future<void> deleteProject(String name) => _project(name).delete();

  @override
  PromptLibrary library(String? project) =>
      _ref.read(_project(project).library);

  @override
  Memories memories(String? project) => _project(project).memories;

  Project _project(String? name) =>
      _ref.read(projectProvider(localProject(name)));

  void dispose() {
    _hub.servedProjects.removeListener(_servedProjects);
    for (final subscription in _projects.values.expand((s) => s)) {
      subscription.close();
    }
    _projects.clear();
    _app.close();
    _sandbox.close();
    _hub.servedChats.removeListener(_served);
    for (final subscription in _watching.values) {
      subscription.close();
    }
    _watching.clear();
    _published.clear();
  }
}

final remoteTurnDriverProvider = Provider<RemoteTurnDriver>((ref) {
  final driver = RemoteTurnDriver(ref, ref.watch(syncHubProvider));
  ref.onDispose(driver.dispose);
  return driver;
});
