import "dart:async";

import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_riverpod/misc.dart" show ProviderListenable;
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/chat_log.dart";
import "package:entoli_core/model/chat_repository.dart";
import "package:entoli_core/model/reminder_alarms.dart";
import "package:entoli_core/model/answer.dart";
import "package:entoli_core/model/background_report.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/reaction.dart";
import "package:entoli_core/model/project_settings.dart"
    show OmadaOrdering, defaultOmadaOrdering;
import "package:entoli_core/model/room/chat_room.dart";
import "package:entoli_core/model/room/room_state.dart";
import "package:entoli_core/model/room/roster.dart";
import "package:entoli_core/model/room/sub_agent_rooms.dart";
import "package:entoli_core/model/agent_backend.dart" show ConversationRef;
import "package:entoli_core/model/sub_agents.dart" show ChatSubAgents;
import "package:entoli_core/transcript/translation.dart";

import "../core/l10n/translation.dart";
import "../providers.dart";
import "hosted_chat.dart";
import "open_chats.dart";

/// A chat on this device: the [ChatRoom] that drives it, held by Riverpod.
/// What is here is what the room is not — the services around a turn:
/// naming the chat, saying a failure out loud, compacting a session that has
/// grown.
class ChatController extends Notifier<ChatViewState>
    implements HostedChat, RoomHost {
  ChatController(this.chatId);

  @override
  bool get rulesWritable => true;

  final String chatId;

  late ChatRoom _room;
  final _gate = _TurnGate();

  @override
  ChatViewState build() {
    _room = ChatRoom(
      ConversationRef.chat(chatId),
      ref.read(chatRepositoryProvider),
      this,
    );
    final room = _room;
    final open = ref.read(openChatsProvider)
      ..hold(
        chatId,
        keepAlive: ref.keepAlive,
        // What it left running is still to report back, and only a room
        // that is open hears it.
        working: () =>
            _gate.isBusy ||
            room.owesAWake ||
            room.holdsExchanges ||
            state.isRunning ||
            state.runningJobs.isNotEmpty ||
            state.runningSubAgents.isNotEmpty,
      );
    // Kept alive past its page: clear a controller that outlived it, or its
    // id re-opens the deleted chat from memory.
    final deletionSub = ref.read(chatRepositoryProvider).changes.listen((
      event,
    ) {
      if (event is Deleted && event.chatId == chatId) room.reset();
    });
    // A switch to a model with a smaller window: the session sized against
    // the old one may be past the new one's threshold, and the next turn would
    // send all of it — to a CLI program as one line on its stdin.
    ref.listen(contextWindowProvider(chatId), (previous, next) {
      final (before, now) = (previous?.value, next.value);
      if (before != null && now != null && now < before) {
        unawaited(_gate.compact(_maybeAutoCompact));
      }
    });
    ref.onDispose(() {
      open.dropped(chatId);
      room.dispose();
      deletionSub.cancel();
    });
    return room.state;
  }

  // The room's host.

  @override
  late final RoomSettings settings = _ChatSettings(() => ref);

  @override
  void stateChanged(ChatViewState next) {
    if (ref.mounted) state = next;
  }

  @override
  void firstSaid(String text) => unawaited(_maybeNameChat(text));

  @override
  Future<void> turnEnded(TurnEnd? reason, String errorLine) =>
      _notifyFailure(reason, errorLine);

  @override
  ChatSubAgents get subAgents => ref.read(chatSubAgentsProvider(chatId));

  @override
  void report(ConversationRef to, BackgroundReport report) =>
      ref.read(subAgentRoomsProvider).report(to, report);

  @override
  void settledDone() {
    unawaited(_gate.compact(_maybeAutoCompact));
    unawaited(_maybeSuggestReplies());
  }

  // What the page drives.

  /// Completes with the last [TurnEnd] when every turn in flight now is over.
  /// Null where nothing is running. See [ChatRoom.turnDone].
  @override
  Future<TurnEnd?>? get turnDone => _room.turnDone;

  @override
  String get replyText => _room.replyText;

  /// See [ChatRoom.ask]: what a sub-session is told by the chat that
  /// started it. Said once any compaction has landed, as a send is.
  @override
  Future<Answer> ask(Message say) async {
    // Through the gate to be said, not to be answered: an answer may never
    // come, and the chat is not busy for waiting on one. In a record, since
    // an async body returning the future itself would await it.
    final asked = await _gate.enter(() async => (answer: _room.ask(say)));
    return asked.answer;
  }

  @override
  void applyState(ChatState written) => _room.applyState(written);

  @override
  void applyTitle(String title) => _room.applyTitle(title);

  @override
  Future<void> send(
    String text, {
    List<Attachment> attachments = const [],
    bool queue = false,
    bool spoken = false,
  }) => _gate.enter(
    () => _room.send(
      text,
      attachments: attachments,
      queue: queue,
      spoken: spoken,
    ),
  );

  @override
  Future<void> exchange(VoiceExchange exchange) => _room.exchange(exchange);

  @override
  Future<void> queueSteer(String id) => _room.queueSteer(id);

  @override
  Future<bool> steerQueued(String id) => _room.steerQueued(id);

  @override
  Future<Draft?> withdrawSay(String id) => _room.withdrawSay(id);

  @override
  Future<void> removeSay(String id) => _room.removeSay(id);

  @override
  @override
  bool steers(String text) => _room.steers(text);

  @override
  Future<void> resume() => _gate.enter(_room.resume);

  @override
  Future<void> editAndResend(String messageId, String text) =>
      _gate.enter(() => _room.editAndResend(messageId, text));

  @override
  Future<void> regenerate(String messageId) =>
      _gate.enter(() => _room.regenerate(messageId));

  @override
  Future<void> react(String messageId, Reaction reaction) =>
      _room.react(messageId, reaction);

  @override
  Future<void> setCardState(String callId, Map<String, dynamic>? state) =>
      _room.setCardState(callId, state);

  @override
  Future<void> answerIntegration(String requestId, IntegrationAnswer answer) =>
      _room.answerIntegration(requestId, answer);

  @override
  Future<void> stepThread(String messageId, int step) =>
      _room.stepThread(messageId, step);

  @override
  Future<void> deleteThread(String messageId) => _room.deleteThread(messageId);

  @override
  Future<void> abort() => _room.abort();

  /// See [ChatRoom.interrupt].
  @override
  Future<void> interrupt() => _room.interrupt();

  @override
  Future<void> respondApproval(
    String approvalId,
    ApprovalResponse r, {
    ToolApproval? approval,
  }) async {
    await _room.respondApproval(approvalId, r, approval: approval);
    if (!ref.mounted) return;
    // A project-tier answer (always in project) wrote `project.json` behind
    // the settings page's back: the provider loaded once at startup and its
    // state is stale until told. Same for the chat's `meta.json`, whose
    // change the repository already streams.
    ref.invalidate(projectSettingsProvider(null));
    ref.invalidate(projectSettingsProvider(state.chat?.state.project));
  }

  @override
  Future<void> answerQuestions(String requestId, List<String?> answers) =>
      _room.answerQuestions(requestId, answers);

  // The services around a turn.

  /// Name the chat after what started it, unless it is headless — a reminder's
  /// chat is already named. Nothing waits on this: it is a model call of its
  /// own, and the turn it belongs to is already under way.
  ///
  /// Guards after each await, before any read of [state]: an invalidated
  /// controller (a chat moved while a turn was starting) keeps its in-flight
  /// futures, and a read through the disposed notifier throws.
  Future<void> _maybeNameChat(String prompt) async {
    if (!ref.mounted) return;
    final repo = ref.read(chatRepositoryProvider);
    if (await _isHeadless()) return;
    final title = await repo.suggestTitle(prompt);
    if (!ref.mounted) return;
    final chat = state.chat;
    if (title == null || chat == null) return;
    applyTitle(title);
    await repo.retitle(chatId, title);
    if (!ref.mounted) return;
    ref.invalidate(chatListProvider);
  }

  /// Suggest replies under the answer the room settled on.
  Future<void> _maybeSuggestReplies() async {
    if (!ref.mounted) return;
    final suggester = ref.read(chatRepositoryProvider).replySuggester;
    final thread = state.chat?.messages ?? const <Message>[];
    // A settle can drain a queued message into the next turn first, whose
    // reply is still being written. Checked before the meta read, which
    // most settles need not pay for.
    if (suggester == null || state.isRunning || !suggester.wants(thread)) {
      return;
    }
    if (await _isHeadless() || !ref.mounted) return;
    final suggested = await suggester.suggest(thread);
    if (ref.mounted && suggested != null) await _room.suggest(suggested);
  }

  /// Compacts when the session has grown past the configured share of the
  /// model's window: once the room settles, and when the chat's model changes
  /// to one with a smaller window. Runs unawaited, the next turn waiting on it
  /// at the [_TurnGate], and refuses while anything else is running, which
  /// the compaction also guards.
  ///
  /// Skipped where nothing has reported a usage: a provider that says
  /// nothing and a chat with no turn yet are both "unknown", and compacting
  /// on a guess is not this feature's business — the estimate lives in the
  /// summarizer's own budget, where a too-big ask is read in pieces, not here.
  Future<void> _maybeAutoCompact() async {
    if (!ref.mounted) return;
    // The backend's one per-chat fact: the newest request's reading of the
    // session, which a model switch is measured against too.
    final used = ref.read(agentBackendProvider).usageFor(chatId);
    if (used == null) return;
    // Never throws: a turn waits on this, and must not fail for it.
    try {
      await _room.compactIfFull(used: used);
    } catch (e) {
      logFailure("compact", "auto-compact failed", e);
    }
  }

  /// The notification. A failure the user cannot see is a failure the app has
  /// to say — the turn is over, the chat is on disk, and the tap opens it.
  /// [line] is what the failing turn reported. Gated on the app being hidden
  /// and the chat not headless: a trigger's completion is its manager's,
  /// and a second would be a double. Where the platform has no notification
  /// route the port is the no-op it always was.
  Future<void> _notifyFailure(TurnEnd? reason, String line) async {
    if (reason != TurnEnd.error) return;
    if (!ref.read(appHiddenProvider)) return;
    if (await _isHeadless() || !ref.mounted) return;
    final alarms = ref.read(reminderAlarmsProvider);
    final tr = ref.read(translationProvider);
    final title = state.chat?.state.title ?? tr.chat.chatFailed;
    await alarms.notify(
      title: title,
      body: line.isEmpty ? tr.chat.theTurnFailed : line,
      chatId: chatId,
      channel: ReminderAlarms.turnFailureChannel,
    );
  }

  /// A chat nobody watches — a trigger's — is its manager's to notify.
  Future<bool> _isHeadless() async =>
      (await ref.read(chatRepositoryProvider).loadMeta(chatId)).headless ==
      true;
}

/// What a room on this device runs by: the project's settings over the
/// app's, each read when the room asks.
class _ChatSettings implements RoomSettings {
  _ChatSettings(this._currentRef);

  /// The `ref` of the build that asks: a rebuild keeps the notifier and
  /// retires the `ref` its last build read through.
  final Ref Function() _currentRef;

  Ref get _ref => _currentRef();

  @override
  Roster roster(String? project) => Roster(
    omada: _ref.read(omadaOnProvider(project)),
    library: _ref.read(promptLibraryProvider(project)),
  );

  /// The project's pick, else the app default, else relay.
  @override
  OmadaOrdering ordering(String? project) =>
      _ref.read(projectSettingsProvider(project)).omadaOrdering ??
      _ref.read(appSettingsProvider).omadaOrdering ??
      defaultOmadaOrdering;

  /// Dispatch waves, not turns — a three-member fan-out is one generation
  /// whatever it fans out to. The user speaking resets the count: the cap is
  /// about agents talking to each other without end, not about how long a
  /// conversation may run.
  @override
  int maxGenerations(String? project) =>
      _ref.read(projectSettingsProvider(project)).omadaMaxGenerations ??
      _ref.read(appSettingsProvider).omadaMaxGenerations;

  @override
  RetryPolicy get retry => RetryPolicy(
    rounds: _ref.read(appSettingsProvider).turnRetries,
    wait: _ref.read(retryBackoffProvider),
  );
}

/// What a turn passes on its way to the room: an automatic compaction under
/// way holds it, since a turn started under one would send the session the
/// compaction is about to replace.
class _TurnGate {
  int _entering = 0;
  Future<void>? _compacting;

  /// A turn being started or a compaction under way: not yet a running turn,
  /// and work all the same.
  bool get isBusy => _entering > 0;

  /// [run], once any compaction under way has landed. With none, [run]
  /// starts synchronously, as the page expects of a send.
  Future<T> enter<T>(Future<T> Function() run) {
    final pending = _compacting;
    if (pending == null) return _counted(run);
    return _counted(() async {
      await pending;
      return run();
    });
  }

  /// Run [compact] behind the one under way rather than joined to it: that
  /// one may have read the window before a model switch shrank it.
  Future<void> compact(Future<void> Function() compact) {
    final ahead = _compacting;
    late final Future<void> mine;
    mine =
        _counted(() async {
          await ahead;
          await compact();
        }).whenComplete(() {
          if (identical(_compacting, mine)) _compacting = null;
        });
    return _compacting = mine;
  }

  Future<T> _counted<T>(Future<T> Function() run) async {
    _entering++;
    try {
      return await run();
    } finally {
      _entering--;
    }
  }
}

/// Disposed once nothing listens and [OpenChats] lets it go.
final chatControllerProvider = NotifierProvider.autoDispose
    .family<ChatController, ChatViewState, String>(ChatController.new);

/// The chat [id] as this device drives it. The one way to the
/// controller from outside this file: reading it builds one, and loads the
/// conversation.
ProviderListenable<HostedChat> hostedChatOf(String id) =>
    chatControllerProvider(id).notifier;

/// Every sub-agent's room, kept while its chat is: a deleted chat's go with
/// it.
final subAgentRoomsProvider = Provider<SubAgentRooms>((ref) {
  final repo = ref.watch(chatRepositoryProvider);
  // Built, a chat's room loads and hears the inbox; the open chats keep it
  // while the turn a report wakes runs.
  final rooms = SubAgentRooms(
    repo,
    openChat: (id) => ref.read(chatControllerProvider(id)),
    maxInBackground: ref.watch(agentBackendProvider).subAgentsAtOnce,
  );
  final deleted = repo.changes.listen(rooms.hear);
  ref.onDispose(deleted.cancel);
  return rooms;
});

/// A chat's sub-agents at work, which its room lists and its Stop reaches.
final chatSubAgentsProvider = Provider.family<ChatSubAgents, String>(
  (ref, chatId) => ref.watch(subAgentRoomsProvider).of(chatId),
);

/// Stop whatever turns are running the way the app going away stops them:
/// **interrupted rather than aborted**. See "Carrying on an interrupted turn"
/// for why, and for what this does not reach.
Future<void> interruptLiveTurns(ProviderContainer container) => container
    .read(subAgentRoomsProvider)
    .leave(
      () => Future.wait([
        for (final id
            in container.read(agentBackendProvider).runningTurns.value)
          if (container.exists(chatControllerProvider(id)))
            container.read(hostedChatOf(id)).interrupt(),
      ]),
    );
