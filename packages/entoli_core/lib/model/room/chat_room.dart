import "dart:async";

import "package:collection/collection.dart";
import "package:uuid/uuid.dart";

import "../agent_backend.dart";
import "../answer.dart";
import "../background_report.dart";
import "../chat_log.dart";
import "../chat_repository.dart";
import "../goal.dart";
import "../log.dart";
import "../models.dart";
import "../prompt_library.dart" show nameOf;
import "../reaction.dart";
import "../reply_suggestions.dart";
import "../sub_agents.dart";
import "../wired_skill.dart";
import "agent.dart";
import "answers.dart";
import "background.dart";
import "call_notes.dart";
import "compactions.dart";
import "floor.dart";
import "goal_changes.dart";
import "held_stops.dart";
import "integration_answers.dart";
import "loading.dart";
import "opening.dart";
import "queued_says.dart";
import "rewrites.dart";
import "room_command.dart";
import "room_host.dart";
import "room_log.dart";
import "room_reactions.dart";
import "room_state.dart";
import "room_view.dart";
import "roster.dart";
import "sitting.dart";
import "steers.dart";
import "thread_changes.dart";
import "turn.dart";
import "turn_waits.dart";
import "voice_exchanges.dart";
import "withdrawals.dart";

export "room_host.dart";
export "sitting.dart" show Stop;
export "turn.dart" show Backoff, RetryPolicy, exponentialBackoff;

/// A conversation is a room: a chat, with the user and its participants —
/// Athena alone, or with Omada on every agent of the project's library — or
/// a sub-agent's, with the conversation that started it in the user's place.
/// One engine for both: a sub-agent is steered, queued, retried and carried
/// on the way a chat is.
///
/// The room is who decides: what a say becomes — a steer, a turn now, a turn
/// later — who answers it, and what follows when a turn ends. What it decides
/// with is each a piece of its own: [Turn] runs one participant's turn to its
/// end, [Floor] holds the order of speaking and the [Sitting] a stop ends,
/// [Steers] what is said to a running turn, [Roster] who a message addresses,
/// and [Answers], [HeldStops], [Withdrawals], [RoomReactions], [TurnWaits],
/// [CallNotes], [IntegrationAnswers], [GoalChanges], [Compactions],
/// [ThreadChanges], [Rewrites], [VoiceExchanges] and [Background] each own the
/// one thing they are named for.
/// See "The room and its participants" in
/// `packages/entoli_core/lib/model/room/AGENTS.md`.
///
/// Invariants:
/// - An agent has at most one turn in flight.
/// - `state.isRunning` says whether a turn is in flight: [RoomView] reads it
///   off the turn table, and nothing sets it.
/// - A message's `addressees` is stamped once, where it is written, and the
///   room schedules off the stamp rather than re-reading the text.
class ChatRoom {
  ChatRoom(this.conversation, this._repo, this._host) {
    // Built here rather than on first use: each listens from the start.
    _loading = Loading(_load());
    _waits = TurnWaits(_view, _repo, chatId, _subAgents, _turns);
    _background = Background(
      conversation,
      _repo,
      _subAgents,
      _view,
      loading: _loading,
      note: _notes.event,
      wake: (notification) => _prompt(notification, sender: MessageSender.app),
    );
    // Not from the constructor itself: the holder is still building on this
    // call. A report posted while no room was open is heard once this one is.
    unawaited(
      _loading.done.then((_) {
        _background
          ..list()
          ..wakeIfQuiet();
        if (state.chat case final chat?) {
          unawaited(_subAgents.carryOnBackground(chat.messages));
        }
      }),
    );
  }

  final ConversationRef conversation;
  String get chatId => conversation.chatId;
  final ChatRepository _repo;
  final RoomHost _host;

  /// The first read of the chat off disk. **Whatever may be the first thing
  /// asked of a room waits on it**; see `Loading` in the room's notes.
  late final Loading _loading;

  static const _uuid = Uuid();

  late final RoomView _view = RoomView(
    _host.stateChanged,
    running: () => _turns.isNotEmpty,
  );
  late final RoomLog _log = RoomLog(_repo, conversation);
  late final ChatSubAgents _subAgents = _host.subAgents;
  late final Background _background;
  late final Rewrites _rewrites = Rewrites(_view, _repo);
  late final ThreadChanges _threads = ThreadChanges(_view, _rewrites, _loading);
  late final GoalChanges _goalChanges = GoalChanges(
    _view,
    _log,
    say: _prompt,
    note: _note,
  );
  late final Compactions _compactions = Compactions(
    _view,
    _repo,
    conversation,
    _rewrites,
    _loading,
    lead: (chat) => _settings.rosterOf(chat).lead,
    open: _openTurn,
  );

  final Turns _turns = Turns();
  final _stops = StopHolds();
  late final Answers _answers = Answers(_view);
  late final Withdrawals _withdrawals = Withdrawals(_view, _log, _loading);
  late final RoomSettings _settings = _host.settings;
  late final Floor _floor = Floor(
    _view,
    _log,
    _turns,
    _settings,
    open: _openTurn,
    unsent: _answers.unsent,
  );
  late final Steers _steers = Steers(
    _view,
    _repo,
    chatId,
    _turns,
    _floor,
    _settings,
    withdrawn: _answers.unsent,
  );
  late final QueuedSays _queued = QueuedSays(
    _view,
    _log,
    _repo,
    chatId,
    _floor,
    _steers,
    withdrawn: _answers.unsent,
    newId: _uuid.v4,
  );
  late final RoomReactions _reactions = RoomReactions(
    _view,
    _log,
    _floor,
    _loading,
    newId: _uuid.v4,
  );
  late final VoiceExchanges _exchanges = VoiceExchanges(
    _view,
    _floor,
    _loading,
    compose: (said) => _compose(state.chat!, said, const [], spoken: true),
    newId: _uuid.v4,
    firstSaid: _host.firstSaid,
  );
  late final TurnWaits _waits;
  late final IntegrationAnswers _integrations = IntegrationAnswers(
    _view,
    _repo,
    _floor,
    _loading,
  );
  late final CallNotes _notes = CallNotes(_view, _log, _repo, chatId, _loading);
  late final TurnRoom _forTurns = _RoomForTurns(this);

  /// The room as the page reads it.
  ChatViewState get state => _view.state;

  bool get _disposed => _view.isClosed;

  /// Completes once the conversation is read, so [state] holds it.
  Future<void> get loaded => _loading.done;

  Future<void> _load() async {
    try {
      final chat = await _repo.openConversation(conversation);
      if (!_disposed) _view.show(state.copyWith(chat: chat));
    } catch (e) {
      // Deleted under us — swept for its TTL, or removed on a paired device.
      // Left unsaid the page keeps a spinner up with nothing behind it.
      logFailure("chat", "could not open $conversation", e);
    }
  }

  /// Forget the chat: it was deleted, and a room that outlived its page must
  /// not re-open it from memory. Whoever asked it something has no answer
  /// coming, and nothing waits to be said.
  void reset() {
    _view.show(ChatViewState());
    _floor.clear();
    _exchanges.clear();
    _answers.close();
  }

  /// The holder is gone: running turns stop being listened to, nothing the
  /// room still has in flight reaches it, and its card states are written
  /// and let go.
  void dispose() {
    _view.close();
    _floor.clear();
    _answers.close();
    if (conversation.isChat) unawaited(_repo.cards.unload(chatId));
    _background.dispose();
    _waits.dispose();
    for (final turn in _turns.all) {
      turn.dispose();
    }
  }

  /// Completes with the last [TurnEnd] when every turn in flight now is over.
  /// A caller that starts a turn through [send] or [resume] and needs to know
  /// when it is done — the trigger runner, a voice handover — awaits this.
  /// Null where nothing is running.
  Future<TurnEnd?>? get turnDone => _turns.done;

  /// The text of the newest message: a running turn's reply, while it is the
  /// only turn.
  String get replyText => state.chat?.messages.lastOrNull?.plainText ?? "";

  /// A report waits to wake the agent: the room has to stay open to hear it.
  bool get owesAWake => _background.owesAWake;

  /// See [VoiceExchanges.isHolding].
  bool get holdsExchanges => _exchanges.isHolding;

  /// Take a state written elsewhere — the sidebar pinning this chat — in
  /// place. Reloading instead would dispose a running turn. Nothing to do
  /// where the chat is not loaded yet: it reads the same write off disk.
  void applyState(ChatState written) =>
      _view.updateChat((chat) => chat.copyWith(state: written));

  /// Retitle in place, for the same reason.
  void applyTitle(String title) => _view.updateChat(
    (chat) => chat.copyWith(state: chat.state.copyWith(title: title)),
  );

  // What is said to the room.

  /// The composer's own path: what it is holding becomes files under the chat
  /// before anything else, since from here on a prompt is its parts. Said
  /// while a turn runs, it steers that turn — read at its next step — unless
  /// [queue] asks for it to wait, or no running turn is its addressee's; a
  /// queued say is on the log as it stands and answered when the room's order
  /// reaches it.
  ///
  /// A `/skill` flagged `invocation: callback` is a [RoomCommand], and is
  /// asked before any of that.
  ///
  /// [spoken] is a say from voice mode, whose reply is read aloud. Said while
  /// a turn runs, it takes along what was said to the voice meanwhile.
  Future<void> send(
    String text, {
    List<Attachment> attachments = const [],
    bool queue = false,
    bool spoken = false,
  }) async {
    await _loading.done;
    if (state.chat == null) return;
    if (wiredSkillFromText(text) case (:final skill, :final arguments)) {
      return _command(skill).sent(arguments);
    }
    final project = state.chat!.state.project;
    final prompt = await _repo.serverPrompts.sentBy(text, project: project);
    final files = await _repo.saveAttachments(chatId, attachments);
    final chat = state.chat;
    if (chat == null) return;
    await _say(
      chat,
      _compose(
        chat,
        text,
        [...files, ?prompt],
        spoken: spoken,
        voiceContext: spoken && _view.isRunning ? _exchanges.take() : const [],
      ),
      steer: !queue,
    );
  }

  /// Say [say]: steering the running turn it addresses, where [steer] asks
  /// and one takes it, and as a turn of its own otherwise.
  Future<void> _say(Chat chat, Message say, {bool steer = true}) async {
    if (steer && _view.isRunning && _steers.offer(_floor.stamped(say))) {
      return;
    }
    // Said first, and [say] takes the last place from any turn to carry on.
    if (!_view.isRunning) unawaited(_exchanges.land());
    await _floor.sayInTurn(chat, say);
  }

  /// Say [message], composed elsewhere — what the conversation that started
  /// a sub-agent tells it — and complete with the reply that answers it once
  /// that reply's turn is over. It steers the turn under way where there is
  /// one and opens one where there is not; a command in it runs as its turn
  /// opens, as one queued does. Where it names several members the first
  /// turn to end answers it. Nothing answers it where a stop or a failure
  /// dropped it first, or it was taken back.
  Future<Answer> ask(Message message) async {
    await _loading.done;
    final chat = state.chat;
    if (chat == null || _disposed) return const Answer.none();
    final answer = _answers.awaiting(message.id);
    await _say(chat, message);
    return answer;
  }

  /// See [VoiceExchanges.add].
  Future<void> exchange(VoiceExchange exchange) => _exchanges.add(exchange);

  /// See [Withdrawals.beforeItsTurn].
  Future<void> withdraw(Message say) => _withdrawals.beforeItsTurn(say);

  /// See [RoomReactions.toggle].
  Future<void> react(String messageId, Reaction reaction) =>
      _reactions.toggle(messageId, reaction);

  /// See [IntegrationAnswers.say].
  Future<void> answerIntegration(String requestId, IntegrationAnswer answer) =>
      _integrations.say(requestId, answer);

  /// See [CallNotes.moveCard].
  Future<void> setCardState(String callId, Map<String, dynamic>? to) =>
      _notes.moveCard(callId, to);

  /// Keep [suggested] under its answer.
  Future<void> suggest(SuggestedReplies suggested) => _notes.event(
    suggested.answerId,
    SuggestedReplies.eventKind,
    suggested.toJson(),
  );

  // Steering a running turn.

  /// Whether [text], sent now, would steer a running turn rather than wait
  /// for it: the composer asks, to offer the choice only where there is one.
  bool steers(String text) {
    final chat = state.chat;
    return chat != null &&
        _steers.turnFor(_floor.stamped(_compose(chat, text, const []))) != null;
  }

  /// See [Steers.queue].
  Future<void> queueSteer(String id) => _steers.queue(id);

  /// See [QueuedSays.steer].
  Future<bool> steerQueued(String id) => _queued.steer(id);

  /// Take back the say [id], steering or queued, as the composer held it.
  /// Null where a turn already has it.
  Future<Draft?> withdrawSay(String id) async =>
      await _steers.withdraw(id) ?? await _queued.withdraw(id);

  /// Remove the say [id], steering or queued, before a turn has it.
  Future<void> removeSay(String id) async {
    await _steers.remove(id);
    await _queued.remove(id);
  }

  // Carrying on, and answering again.

  /// Carry on the turn the chat was cut off in: what this produces goes on
  /// the end of the reply already there, by whoever wrote it.
  Future<void> resume() async {
    await _loading.done;
    final chat = state.chat;
    if (chat == null || _disposed) return;
    if (_view.isRunning || !chat.unfinished) return;
    // What a turn can be carried on from is a reply; a command's turn is
    // ruled out by its prompt, in `endsUnfinished`.
    final at = chat.messages.lastIndexWhere(
      (m) => m.role == MessageRole.assistant,
    );
    if (at < 0) return;
    final reply = chat.messages[at];
    // The say before it, past any sibling's reply to the same one. A
    // handed-off reply's too: the log does not say which reply handed off.
    final say = chat.messages
        .take(at)
        .lastWhereOrNull((m) => m.role == MessageRole.user);
    final turn = _seat(reply.id, nameOf(reply.author)!, answers: say?.id);
    _stopIfHeld(turn);
    await turn.carryOn();
  }

  /// Carry on the cut-off turn answering the say named [sayId], and complete
  /// with its answer once that turn is over: what a sub-agent carried on
  /// after a restart owes its caller.
  Future<Answer> resumeAnswering(String sayId) async {
    await _loading.done;
    final answer = _answers.awaiting(sayId);
    await resume();
    // Nothing was carried on: the answer is what the log holds, unfinished.
    if (_turns.answering(sayId) == null) _answers.unanswered(sayId);
    return answer;
  }

  /// Resend a message with new text, as another thread beside it. The file
  /// parts come across as they are: the resources are already under this
  /// chat, and branching leaves the message they belong to where it is.
  Future<void> editAndResend(String messageId, String text) async {
    await _loading.done;
    final chat = state.chat;
    if (chat == null || _view.isRunning) return;
    final prompt = chat.promptOf(messageId);
    // A reaction is not text to edit: rebuilt from text it would be lost.
    if (prompt == null || prompt.reaction != null) return;
    await _prompt(text, files: prompt.files.toList(), replacing: prompt);
  }

  /// Run the turn again, as another thread beside the reply already there.
  /// The prompt is the branch point and is not written a second time. It is
  /// answered as it would be routed now: by the agent it named while that
  /// agent is still in the room, by the default route otherwise.
  Future<void> regenerate(String messageId) async {
    await _loading.done;
    final chat = state.chat;
    if (chat == null || _view.isRunning) return;
    final prompt = chat.promptOf(messageId);
    if (prompt == null) return;
    await _openTurn(prompt, replacing: chat.replyOf(messageId));
  }

  /// Read the thread beside the one [messageId] is on. [step] is -1 or 1.
  Future<void> stepThread(String messageId, int step) =>
      _threads.step(messageId, step);

  /// Delete the thread [messageId] heads, and everything below it.
  Future<void> deleteThread(String messageId) => _threads.delete(messageId);

  /// See [Compactions.ifFull].
  Future<void> compactIfFull({int? used}) => _compactions.ifFull(used: used);

  // Stopping.

  /// Stop the room as the user does: every running turn ends `aborted`, and
  /// what was waiting to be said is dropped.
  Future<void> abort() => _stopAll(Stop.abort);

  /// Stop the room as the app going away does: every turn is cancelled and
  /// its log left open, so the chat offers to carry it on.
  Future<void> interrupt() => _stopAll(Stop.interrupt);

  /// Stop the turn answering [sayId] as it begins, where it has not; where
  /// it runs, the room stops whole, its siblings' turns too.
  Future<void> stopAnswering(String sayId, Stop how) async {
    if (_turns.answering(sayId) != null) return _stopAll(how);
    _stops.hold(sayId, how);
  }

  /// The stops [stopAnswering] holds for turns that have not begun.
  HeldStops get heldStops => _stops;

  /// A stop held for the say [turn] answers stops the room as it begins,
  /// as [stopAnswering] does one that runs. Not awaited: the turn is begun
  /// first, and ends at once.
  void _stopIfHeld(Turn turn) {
    final how = _stops.take(turn.answers);
    if (how == null) return;
    unawaited(
      _stopAll(how).catchError(
        (Object e) => logFailure("chat", "could not stop $conversation", e),
      ),
    );
  }

  /// The room stops whole: its sitting is stopped before the agent is
  /// cancelled — cancelling closes the stream, so a turn may finish from
  /// its stream's end and has to decide the same thing — then each turn is
  /// finished.
  ///
  /// Post: none of the turns it found is in flight.
  Future<void> _stopAll(Stop how) async {
    final turns = _turns.all;
    // With no turn too: one just off the table may be about to hand off.
    _floor.stop(how);
    if (turns.isEmpty) return;
    Future<void> cancel() => _repo.abort(conversation);
    try {
      await (how == Stop.interrupt
          ? _subAgents.interrupting(cancel)
          : cancel());
    } finally {
      // Where the cancel threw too, or the turns stay seated.
      await Future.wait([for (final turn in turns) turn.finish()]);
    }
  }

  // What a turn waits on.

  /// See [TurnWaits.respondApproval].
  Future<void> respondApproval(
    String approvalId,
    ApprovalResponse r, {
    ToolApproval? approval,
  }) => _waits.respondApproval(approvalId, r, approval: approval);

  /// See [TurnWaits.answerQuestions].
  Future<void> answerQuestions(String requestId, List<String?> answers) =>
      _waits.answerQuestions(requestId, answers);

  // Saying: now, in turn, or later.

  /// Say [text] to an idle room and run the turn it starts. [files] are
  /// already under the chat's `resources/`. [replacing] makes it another
  /// thread beside a prompt already in the conversation — an edit — which
  /// answers for itself rather than through the schedule.
  Future<void> _prompt(
    String text, {
    List<MessagePart> files = const [],
    Message? replacing,
    MessageSender? sender,
  }) async {
    final chat = state.chat;
    if (chat == null || _view.isRunning) return;
    final say = _compose(chat, text, files, sender: sender);
    if (replacing != null) return _openTurn(say, replacing: replacing);
    await _floor.sayNow(chat, say);
  }

  /// Put [text] on the log as said, with no turn to answer it.
  Future<void> _note(String text) async {
    final chat = state.chat;
    if (chat == null) return;
    await _floor.land([_floor.stamped(_compose(chat, text, const []))]);
  }

  Message _compose(
    Chat chat,
    String text,
    List<MessagePart> files, {
    bool spoken = false,
    List<VoiceExchange> voiceContext = const [],
    MessageSender? sender,
  }) => _repo.composeUserPrompt(
    text,
    project: chat.state.project,
    files: files,
    spoken: spoken,
    voiceContext: voiceContext,
    sender: sender,
  );

  // Opening a turn.

  RoomCommand _command(WiredSkill skill) => switch (skill) {
    WiredSkill.compact => _compactions,
    WiredSkill.goal => _goalChanges,
  };

  /// A turn for [handle], with its place in the table.
  ///
  /// Pre: [handle] has no turn in flight.
  Turn _seat(
    String replyId,
    String handle, {
    required String? answers,
    int generation = 0,
  }) {
    final turn = Turn(
      _forTurns,
      replyId: replyId,
      agent: Agent(_repo, conversation, handle, goal: () => state.chat?.goal),
      answers: answers,
      sitting: _floor.sitting,
      generation: generation,
    );
    _turns.seat(turn);
    return turn;
  }

  /// Open a turn on [prompt] — see [Opening] for what it may be — and hand
  /// it to whoever answers.
  ///
  /// The turn takes its seat **before** anything is awaited: a sibling
  /// settling meanwhile would otherwise read the room as settled and hand
  /// off from a wave still opening.
  Future<void> _openTurn(
    Message prompt, {
    Message? replacing,
    String? member,
    int generation = 0,
  }) async {
    final chat = state.chat;
    if (chat == null) return;
    final roster = _settings.rosterOf(chat);
    final opening = Opening.of(
      chat,
      prompt,
      roster: roster,
      newId: _uuid.v4,
      replacing: replacing,
      member: member,
    );
    if (opening == null) return;
    final turn = _seat(
      opening.reply.id,
      opening.answerer,
      answers: opening.say.id,
      generation: generation,
    );
    _view.show(
      state.copyWith(
        chat: opening.chat,
        clearRetry: true,
        clearStatus: true,
        // An automatic compaction's failure is about the conversation as it
        // stood; the next turn's settle is the next try.
        clearCompactFailure: true,
      ),
    );
    // A sub-agent's room borrows its chat's state, and never writes it. What
    // the save returns carries the TTL anchor it resolved, and is kept.
    final saving = conversation.isChat
        ? _repo.saveState(opening.chat.state)
        : null;
    final written = turn.open(opening.records, after: saving);
    try {
      if (saving != null) applyState(await saving);
      await written;
    } catch (e) {
      // Left seated, the room would read as running for ever.
      logFailure("chat", "could not open a turn in $conversation", e);
      return turn.failOpening(e);
    }
    // Only the first message names the chat.
    if (chat.messages.isEmpty) _host.firstSaid(prompt.plainText);

    // Disposed mid-open — a chat moved while a turn was starting. The move
    // aborted whatever was running, so this turn never starts.
    if (_disposed) return;
    // Stopped while it was being written down: the stop has ended it.
    if (turn.isStopped) return;
    _stopIfHeld(turn);
    // One stopped as it begins ends in [Turn.answer], whatever it was to run.
    if (!turn.isStopped && _commandTakes(turn, prompt)) return;
    await turn.answer(
      opening.say,
      history: opening.history,
      compactions: chat.compactions,
      replaces: replacing != null,
      // A say nobody else was asked is the answerer's to answer.
      mayDecline: !roster.byDefault(prompt),
    );
  }

  /// Whether [prompt] is a command that runs [turn] itself, rather than a
  /// say a participant answers.
  bool _commandTakes(Turn turn, Message prompt) {
    if (prompt.role != MessageRole.user) return false;
    final wired = wiredSkillFromText(prompt.plainText);
    return wired != null &&
        _command(wired.skill).opened(turn, prompt, wired.arguments);
  }

  // When a turn is over.

  /// [turn] is over and written down: put it away, and decide what follows.
  ///
  /// A turn that ended `done`, or at its step limit, in a room not stopped
  /// goes on: what was said meanwhile is said next, then its replies hand
  /// off. One that failed or was stopped leaves what waited on the log,
  /// unsent.
  Future<void> _turnEnded(Turn turn, TurnEnd? reason) async {
    if (_disposed) return;
    final ended = reason == TurnEnd.done || reason == TurnEnd.stepLimit;
    // Before any wait, so what is said from here is not dropped with it.
    if (!ended && !turn.isStopped) _floor.turnFailed();
    // Asked again after each wait: a stop landing meanwhile finds the turn's
    // own end already decided.
    bool goesOn() => ended && !turn.isStopped;
    // What was said to the turn and never read goes after it. Landed while
    // the turn still holds the room, so a send racing this queues behind it.
    final unread = _steers.close(turn);
    // Nowhere to land them where the chat was deleted under the turn.
    if (unread.isNotEmpty && state.chat != null) {
      await (goesOn() ? _floor.queue(unread) : _floor.landUnsent(unread));
      if (_disposed) return;
    }
    _turns.leave(turn);
    _answers.turnLeft(turn);
    _floor.turnEnded(turn);
    _view.turnEnded(turn.replyId, reason);
    turn.announce(reason);
    _tellParent(turn, reason);
    try {
      await _host.turnEnded(reason, turn.errorLine);
    } catch (e) {
      // The room still has to put the turn away and go on.
      logFailure("chat", "the host failed at a turn's end", e);
    }
    // Let go meanwhile: its holder's settings are gone with it.
    if (_disposed) return;
    if (!goesOn()) {
      _answers.putAway(turn, reason);
      // What was said since is heard.
      unawaited(
        _floor.dispatchUnlessWaveRuns().then((_) => _exchanges.landIfQuiet()),
      );
      return;
    }
    // The user's own words dispatch ahead of the agents': handoffs read the
    // room at the settle below. Not awaited — the settle asks for its own
    // pass, which this one's completion would only have it wait for.
    unawaited(_floor.dispatchUnlessWaveRuns());
    // After the dispatch, so a say it just ran reads as a running room, and
    // before the asker hears, so whoever asks next finds the compaction.
    if (reason == TurnEnd.done) _host.settledDone();
    _answers.putAway(turn, reason);
    await _floor.settle(reason == TurnEnd.done ? turn.replyId : null);
    // After the settle, whose handoffs are the room's own next turns: a wake
    // waits behind them rather than talking over them.
    unawaited(_exchanges.landIfQuiet());
    _background.wakeIfQuiet();
  }

  /// How a sub-session's turn ended, told to the chat that started it. Only
  /// a turn that chat's agent opened wakes it; the user's own wait for its
  /// next step.
  void _tellParent(Turn turn, TurnEnd? reason) {
    final chat = state.chat;
    final parent = chat?.state.parent;
    if (chat == null || parent == null || !conversation.isChat) return;
    if (SessionReport.ofTurn(chat, turn.replyId, reason) case final report?) {
      _host.report(ConversationRef.chat(parent), report);
    }
  }
}

/// The room as its turns reach it.
final class _RoomForTurns implements TurnRoom {
  _RoomForTurns(this._room);

  final ChatRoom _room;

  @override
  RoomView get view => _room._view;

  @override
  RoomLog get log => _room._log;

  @override
  RetryPolicy get retry => _room._settings.retry;

  /// The roster's read of the parts the reply ends on, sigils on.
  @override
  List<String> routeOf(Turn turn) {
    final chat = _room.state.chat;
    final reply = chat?.messages.firstWhereOrNull((m) => m.id == turn.replyId);
    if (chat == null || reply == null) return const [];
    return _room._settings
        .rosterOf(chat)
        .addressees(reply.copyWith(parts: turn.parts));
  }

  @override
  void steerRead() => _room._steers.show();

  @override
  void goalMoved(Turn turn, GoalEvent event) =>
      _room._goalChanges.moved(event, after: turn.replyId);

  @override
  Future<void> ended(Turn turn, TurnEnd? reason) =>
      _room._turnEnded(turn, reason);
}
