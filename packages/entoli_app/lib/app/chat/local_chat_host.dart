import "dart:async";

import "package:entoli_core/model/agent_backend.dart" show ConversationRef;
import "package:entoli_core/model/answer.dart";
import "package:entoli_core/model/background_report.dart";
import "package:entoli_core/model/chat_log.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/project_settings.dart"
    show OmadaOrdering, defaultOmadaOrdering;
import "package:entoli_core/model/reaction.dart";
import "package:entoli_core/model/reminder_alarms.dart";
import "package:entoli_core/model/room/chat_room.dart";
import "package:entoli_core/model/room/room_state.dart";
import "package:entoli_core/model/room/roster.dart";
import "package:entoli_core/model/sub_agents.dart" show ChatSubAgents;
import "package:entoli_core/transcript/translation.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../providers.dart";
import "../../core/l10n/translation.dart";
import "../hosted_chat.dart";
import "local_chat_source.dart";

/// A chat that runs here: the room, its turn gate and the services around a
/// turn. The commands — what turns it and changes it. Its state is in
/// [LocalChatSource], which this host writes through its room.
class LocalChatHost implements HostedChat, RoomHost {
  LocalChatHost(
    this._ref,
    this.chatId,
    this.source, {
    required ChatSubAgents Function() subAgents,
    required void Function(ConversationRef, BackgroundReport) report,
  }) : _subAgentsOf = subAgents,
       _reportTo = report {
    _room = ChatRoom(
      ConversationRef.chat(chatId),
      _ref.read(chatRepositoryProvider),
      this,
    );
  }

  final Ref _ref;
  late final ProviderContainer _container = _ref.container;
  final String chatId;
  final LocalChatSource source;
  final ChatSubAgents Function() _subAgentsOf;
  final void Function(ConversationRef, BackgroundReport) _reportTo;
  late final ChatRoom _room;
  final _gate = _TurnGate();

  @override
  bool get rulesWritable => true;

  /// Whether this chat must stay open: a turn starting or running, work the
  /// room has not settled, or a background job or sub-agent outliving one.
  bool get working {
    final view = _room.state;
    return _gate.isBusy ||
        _room.owesAWake ||
        _room.holdsExchanges ||
        view.isRunning ||
        view.runningJobs.isNotEmpty ||
        view.runningSubAgents.isNotEmpty;
  }

  void windowShrunk() =>
      unawaited(_compactWith(_maybeAutoCompact, holdFirst: true));

  void reset() => _room.reset();

  void dispose() => _room.dispose();

  // The room's host.

  @override
  late final RoomSettings settings = _ChatSettings(_container);

  @override
  void stateChanged(ChatViewState next) => source.show(next);

  @override
  void firstSaid(String text) => unawaited(_maybeNameChat(text));

  @override
  Future<void> turnEnded(TurnEnd? reason, String errorLine) =>
      _notifyFailure(reason, errorLine);

  @override
  ChatSubAgents get subAgents => _subAgentsOf();

  @override
  void report(ConversationRef to, BackgroundReport report) =>
      _reportTo(to, report);

  @override
  void settledDone() {
    unawaited(_compactWith(_maybeAutoCompact, holdFirst: true));
    unawaited(_maybeSuggestReplies());
  }

  // What the page drives.

  /// Completes with the last [TurnEnd] when every turn in flight now is over.
  /// See [ChatRoom.turnDone].
  @override
  Future<TurnEnd?>? get turnDone => _room.turnDone;

  @override
  String get replyText => _room.replyText;

  @override
  Future<void> get floorFree => _room.floorFree;

  /// See [ChatRoom.ask]: what a sub-session is told by the chat that
  /// started it. Queued behind any compaction, as a send is.
  @override
  Future<Answer> ask(Message say) async {
    // Counted to be said, not to be answered: an answer may never come, and
    // the chat is not busy for waiting on one. In a record, since an async
    // body returning the future itself would await it.
    final asked = await _gate.say(() async => (answer: _room.ask(say)));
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
  }) => _gate.say(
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
  bool steerNow(String id) => _room.steerNow(id);

  @override
  Future<Draft?> withdrawSay(String id) => _room.withdrawSay(id);

  @override
  Future<void> removeSay(String id) => _room.removeSay(id);

  @override
  bool steers(String text) => _room.steers(text);

  @override
  bool get waitingEditable => true;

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
    if (!_ref.mounted) return;
    // A project-tier answer (always in project) wrote `project.json` behind
    // the settings page's back: the provider loaded once at startup and its
    // state is stale until told. Same for the chat's `meta.json`, whose
    // change the repository already streams.
    _ref.invalidate(projectSettingsProvider(null));
    _ref.invalidate(projectSettingsProvider(_room.state.chat?.state.project));
  }

  @override
  Future<void> answerQuestions(String requestId, List<String?> answers) =>
      _room.answerQuestions(requestId, answers);

  // The services around a turn.

  /// Name the chat after what started it, unless it is headless — a reminder's
  /// chat is already named. Nothing waits on this: it is a model call of its
  /// own.
  ///
  /// Guards after each await, before any read of the state: a chat moved
  /// while a turn was starting keeps its in-flight futures, and a read through
  /// its disposed room throws.
  Future<void> _maybeNameChat(String prompt) async {
    if (!_ref.mounted) return;
    final repo = _ref.read(chatRepositoryProvider);
    if (await _isHeadless()) return;
    final title = await repo.suggestTitle(prompt);
    if (!_ref.mounted) return;
    final chat = _room.state.chat;
    if (title == null || chat == null) return;
    applyTitle(title);
    await repo.retitle(chatId, title);
  }

  Future<void> _maybeSuggestReplies() async {
    if (!_ref.mounted) return;
    final suggester = _ref.read(chatRepositoryProvider).replySuggester;
    final state = _room.state;
    final thread = state.chat?.messages ?? const <Message>[];
    // A settle can drain a queued message into the next turn first, whose
    // reply is still being written. Checked before the meta read, which
    // most settles need not pay for.
    if (suggester == null || state.isRunning || !suggester.wants(thread)) {
      return;
    }
    if (await _isHeadless() || !_ref.mounted) return;
    final suggested = await suggester.suggest(thread);
    if (_ref.mounted && suggested != null) await _room.suggest(suggested);
  }

  /// Compacts when the session has grown past the configured share of the
  /// model's window. Runs unawaited, what is said meanwhile held by the room
  /// and the rest waiting at the [_TurnGate]; refuses while anything else is
  /// running.
  ///
  /// Skipped where nothing has reported a usage: a provider that says nothing
  /// and a chat with no turn yet are both "unknown", and the estimate lives in
  /// the summarizer's own budget, not here.
  Future<void> _maybeAutoCompact() async {
    if (!_ref.mounted) return;
    // The backend's one per-chat fact: the newest request's reading of the
    // session, which a model switch is measured against too.
    final used = _ref.read(agentBackendProvider).usageFor(chatId);
    if (used == null) return;
    await _room.compactIfFull(used: used);
  }

  /// Tries a compaction that failed again: the conversation is as it stood
  /// when it failed, so this is the same ask.
  @override
  Future<void> retryCompaction() =>
      _compactWith(_room.retryCompact, holdFirst: true);

  /// Runs [compact] through the [_TurnGate], logging what it throws: a turn
  /// waits on an automatic compaction, and a tap must not fail for one. The
  /// room holds what is said once a compaction starts; [holdFirst] holds it
  /// while one is decided too, or while the one ahead ends, so a say made
  /// meanwhile is not sent against the old window and does not skip it.
  Future<void> _compactWith(
    Future<void> Function() compact, {
    bool holdFirst = false,
  }) {
    Future<void> gated() => _gate.compact(() async {
      if (!_ref.mounted) return;
      try {
        await compact();
      } catch (e) {
        logFailure("compact", "compaction failed", e);
      }
    });
    return holdFirst ? _room.holdingSays(gated) : gated();
  }

  /// A failure the user cannot see is one the app has to say: the turn is
  /// over, the chat is on disk, and the tap opens it. [line] is what the
  /// failing turn reported. Gated on the app being hidden and the chat not
  /// headless: a trigger's completion is its manager's, and a second would be
  /// a double.
  Future<void> _notifyFailure(TurnEnd? reason, String line) async {
    if (reason != TurnEnd.error) return;
    if (!_ref.read(appHiddenProvider)) return;
    if (await _isHeadless() || !_ref.mounted) return;
    final alarms = _ref.read(reminderAlarmsProvider);
    final tr = _ref.read(translationProvider);
    final title = _room.state.chat?.state.title ?? tr.chat.chatFailed;
    await alarms.notify(
      title: title,
      body: line.isEmpty ? tr.chat.theTurnFailed : line,
      chatId: chatId,
      channel: ReminderAlarms.turnFailureChannel,
    );
  }

  /// A chat nobody watches — a trigger's — is its manager's to notify.
  Future<bool> _isHeadless() async =>
      (await _ref.read(chatRepositoryProvider).loadMeta(chatId)).headless ==
      true;
}

/// What a room on this device runs by: the project's settings over the
/// app's, each read when the room asks. Reads through the container: a room
/// let go from its provider may still have a turn settling, and its settings
/// outlive the provider's ref.
class _ChatSettings implements RoomSettings {
  _ChatSettings(this._container);

  final ProviderContainer _container;

  @override
  Roster roster(String? project) => Roster(
    omada: _container.read(omadaOnProvider(project)),
    library: _container.read(promptLibraryProvider(project)),
  );

  /// The project's pick, else the app default, else relay.
  @override
  OmadaOrdering ordering(String? project) =>
      _container.read(projectSettingsProvider(project)).omadaOrdering ??
      _container.read(appSettingsProvider).omadaOrdering ??
      defaultOmadaOrdering;

  /// Dispatch waves, not turns — a three-member fan-out is one generation
  /// whatever it fans out to. The user speaking resets the count: the cap is
  /// about agents talking to each other without end, not about how long a
  /// conversation may run.
  @override
  int maxGenerations(String? project) =>
      _container.read(projectSettingsProvider(project)).omadaMaxGenerations ??
      _container.read(appSettingsProvider).omadaMaxGenerations;

  @override
  RetryPolicy get retry => RetryPolicy(
    rounds: _container.read(appSettingsProvider).turnRetries,
    wait: _container.read(retryBackoffProvider),
  );
}

/// What a turn passes on its way to the room: an automatic compaction under
/// way holds it, since a turn started under one would send the session the
/// compaction is about to replace. A say is not held here but by the room,
/// which shows it queued meanwhile (`Floor.holdWhile`).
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

  /// [say] at once, counted as work until the room has it.
  Future<T> say<T>(Future<T> Function() say) => _counted(say);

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
