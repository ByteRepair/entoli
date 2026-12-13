import "dart:async";

import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/chat_log.dart";
import "package:entoli_core/model/chat_repository.dart";
import "package:entoli_core/model/reminder_alarms.dart";
import "package:entoli_core/agent/builtin_options.dart";
import "package:entoli_core/model/answer.dart";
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
import "package:entoli_core/transcript/turn_driver.dart";
export "package:entoli_core/transcript/turn_driver.dart";

import "../core/l10n/translation.dart";
import "../providers.dart";
import "open_chats.dart";

/// A chat on this device: the [ChatRoom] that drives it, held by Riverpod.
/// What is here is what the room is not — the settings it reads, and the
/// services around a turn: naming the chat, saying a failure out loud,
/// compacting a session that has grown.
class ChatController extends Notifier<ChatViewState>
    implements TurnDriver, RoomHost {
  ChatController(this.chatId);

  @override
  bool get rulesWritable => true;

  final String chatId;

  late ChatRoom _room;

  /// Turns being started and automatic compactions under way, which
  /// [OpenChats] counts as working: a start is not yet a running turn.
  int _inFlight = 0;

  Future<void> _working(Future<void> Function() run) async {
    _inFlight++;
    try {
      await run();
    } finally {
      _inFlight--;
    }
  }

  /// The automatic compaction under way, which a turn starting waits for.
  Future<void>? _compacting;

  /// Queued behind the one under way rather than joined to it: that one may
  /// have read the window before a switch shrank it.
  Future<void> _autoCompact() {
    final ahead = _compacting;
    late final Future<void> mine;
    mine =
        _working(() async {
          await ahead;
          await _maybeAutoCompact();
        }).whenComplete(() {
          if (identical(_compacting, mine)) _compacting = null;
        });
    return _compacting = mine;
  }

  /// [run], once any automatic compaction has landed: a turn started under it
  /// would send the session it is about to replace. With none, [run] starts
  /// synchronously, as the page expects of a send.
  Future<void> _turn(Future<void> Function() run) {
    final pending = _compacting;
    if (pending == null) return _working(run);
    return _working(() async {
      await pending;
      await run();
    });
  }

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
            _inFlight > 0 ||
            room.owesAWake ||
            state.isRunning ||
            state.runningJobs.isNotEmpty ||
            state.runningSubAgents.isNotEmpty,
      );
    // Kept alive past its page: clear a controller that outlived it, or its id re-opens the deleted chat from memory.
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
        unawaited(_autoCompact());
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
  Roster roster(String? project) => Roster(
    omada: ref.read(omadaOnProvider(project)),
    library: ref.read(promptLibraryProvider(project)),
  );

  /// The project's pick, else the app default, else relay.
  @override
  OmadaOrdering ordering(String? project) =>
      ref.read(projectSettingsProvider(project)).omadaOrdering ??
      ref.read(appSettingsProvider).omadaOrdering ??
      defaultOmadaOrdering;

  /// Dispatch waves, not turns — a three-member fan-out is one generation
  /// whatever it fans out to. The project's override wins over the app
  /// default, and the user speaking resets the count: the cap is about agents
  /// talking to each other without end, not about how long a conversation
  /// may run.
  @override
  int maxGenerations(String? project) =>
      ref.read(projectSettingsProvider(project)).omadaMaxGenerations ??
      ref.read(appSettingsProvider).omadaMaxGenerations;

  /// Resolved at the round the same way the approve mode is, so an edit
  /// reaches the next failure rather than the next launch.
  @override
  int get turnRetries => ref.read(appSettingsProvider).turnRetries;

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
  void settledDone() {
    unawaited(_autoCompact());
    unawaited(_maybeSuggestReplies());
  }

  // What the page drives.

  /// Completes with the last [TurnEnd] when every turn in flight now is over.
  /// Null where nothing is running. See [ChatRoom.turnDone].
  Future<TurnEnd?>? get turnDone => _room.turnDone;

  String get replyText => _room.replyText;

  /// See [ChatRoom.ask]: what a sub-session is told by the chat that
  /// started it. Said once any compaction has landed, as a send is.
  Future<Answer> ask(Message say) async {
    late final Future<Answer> answer;
    await _turn(() async {
      answer = _room.ask(say);
    });
    return answer;
  }

  void applyState(ChatState written) => _room.applyState(written);

  void applyTitle(String title) => _room.applyTitle(title);

  @override
  Future<void> send(
    String text, {
    List<Attachment> attachments = const [],
    bool queue = false,
    bool spoken = false,
  }) => _turn(
    () => _room.send(
      text,
      attachments: attachments,
      queue: queue,
      spoken: spoken,
    ),
  );

  @override
  Future<void> queueSteer(String id) => _room.queueSteer(id);

  @override
  Future<Draft?> withdrawSteer(String id) => _room.withdrawSteer(id);

  @override
  bool steers(String text) => _room.steers(text);

  @override
  Future<void> resume() => _turn(_room.resume);

  @override
  Future<void> editAndResend(String messageId, String text) =>
      _turn(() => _room.editAndResend(messageId, text));

  @override
  Future<void> regenerate(String messageId) =>
      _turn(() => _room.regenerate(messageId));

  @override
  Future<void> react(String messageId, Reaction reaction) =>
      _room.react(messageId, reaction);

  @override
  Future<void> setCardState(String callId, Map<String, dynamic>? state) =>
      _room.setCardState(callId, state);

  /// Not on [TurnDriver]: an integration is this device's, so a request is
  /// answered only where the chat lives.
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
  /// through [_turn], and refuses while anything else is running, which the
  /// compact callback also guards.
  ///
  /// Skipped where nothing has reported a usage: a provider that says
  /// nothing and a chat with no turn yet are both "unknown", and compacting
  /// on a guess is not this feature's business — the estimate lives in the
  /// summarizer's own budget, where a too-big ask is read in pieces, not here.
  Future<void> _maybeAutoCompact() async {
    if (!ref.mounted) return;
    final settings = ref.read(appSettingsProvider);
    if (!settings.autoCompact) return;
    // The usage is the backend's one per-chat fact — the newest request's
    // reading of the session — and the window the chat's model's, as the
    // context page reads it.
    final used = ref.read(agentBackendProvider).usageFor(chatId);
    if (used == null) return;
    // Never throws: a turn waits on this, and must not fail for it.
    final int window;
    try {
      window = await ref.read(contextWindowProvider(chatId).future);
    } catch (e) {
      logFailure("compact", "auto-compact could not read the window", e);
      return;
    }
    if (!ref.mounted) return;
    if (used < settings.autoCompactPercent * window ~/ 100) {
      return;
    }
    // Not twice without a turn below the threshold between: the log is the
    // record — a marker covering the last thing said is the same fact, which
    // a reload reads the same way and a failed attempt leaves unset (it wrote
    // no marker, so the next settle may retry).
    final chat = state.chat;
    if (chat == null || state.isRunning) return;
    if (chat.compactions.lastOrNull?.upToMessageId ==
        chat.messages.lastOrNull?.id) {
      return;
    }
    try {
      await _room.compact(instructions: null, recheck: true);
    } catch (e) {
      logFailure("compact", "auto-compact failed", e);
    }
  }

  /// The notification. A failure the user cannot see is a failure the app has
  /// to say — the turn is over, the chat is on disk, and the tap opens it.
  /// [line] is what the failing turn reported. Gated on the app being hidden
  /// and the chat not headless: a reminder's completion is the scheduler's,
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

  /// A chat nobody watches — a reminder's — is the scheduler's to notify.
  Future<bool> _isHeadless() async =>
      (await ref.read(chatRepositoryProvider).loadMeta(chatId)).headless ==
      true;
}

/// Disposed once nothing listens and [OpenChats] lets it go.
final chatControllerProvider = NotifierProvider.autoDispose
    .family<ChatController, ChatViewState, String>(ChatController.new);

/// Every sub-agent's room, kept while its chat is: a deleted chat's go with
/// it.
final subAgentRoomsProvider = Provider<SubAgentRooms>((ref) {
  final repo = ref.watch(chatRepositoryProvider);
  // Built, a chat's room loads and hears the inbox; the open chats keep it
  // while the turn a report wakes runs.
  final rooms = SubAgentRooms(
    repo,
    openChat: (id) => ref.read(chatControllerProvider(id)),
    maxInBackground: const BuiltinOptions().maxConcurrentSubAgents,
  );
  final deleted = repo.changes.listen((event) {
    if (event is Deleted) unawaited(rooms.closeChat(event.chatId));
  });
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
            container.read(chatControllerProvider(id).notifier).interrupt(),
      ]),
    );
