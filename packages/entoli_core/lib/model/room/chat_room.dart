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
import "../plan.dart";
import "../prompt_library.dart" show nameOf;
import "../reaction.dart";
import "../reply_suggestions.dart";
import "../sub_agent_log.dart" show replyTo;
import "../sub_agents.dart";
import "../wired_skill.dart";
import "agent.dart";
import "answers.dart";
import "background.dart";
import "call_notes.dart";
import "compactions.dart";
import "floor.dart";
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
import "sitting.dart";
import "steers.dart";
import "thread_changes.dart";
import "tracked_works.dart";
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
///
/// The room is who decides what a say becomes and who answers it; each piece
/// it decides with lives in its own class. See "The room and its
/// participants" in `packages/entoli_core/lib/model/room/AGENTS.md`.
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
      held: () => _floor.isHeld,
    );
    // Not from the constructor itself: the holder is still building on this
    // call.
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

  /// The first read of the chat off disk; whatever is first asked of a room
  /// waits on it. See `Loading` in the room's notes.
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
  late final TrackedWorks _work = TrackedWorks(
    _view,
    _log,
    say: _sayCommand,
    note: _note,
  );
  late final Compactions _compactions = Compactions(
    _view,
    _repo,
    conversation,
    _rewrites,
    _loading,
    lead: (chat) => _settings.rosterOf(chat).lead,
    say: _sayCommand,
    hold: holdFloor,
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
  /// not re-open it from memory.
  void reset() {
    _view.show(ChatViewState());
    _floor.clear();
    _exchanges.clear();
    _answers.close();
  }

  /// The holder is gone: running turns stop being listened to, and its card
  /// states are written and let go.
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

  /// Completes with the last [TurnEnd] when every turn in flight now is over,
  /// or null where nothing is running.
  Future<TurnEnd?>? get turnDone => _turns.done;

  /// The text of the newest message: a running turn's reply, while it is the
  /// only turn.
  String get replyText => state.chat?.messages.lastOrNull?.plainText ?? "";

  /// A report waits to wake the agent: the room has to stay open to hear it.
  bool get owesAWake => _background.owesAWake;

  /// See [VoiceExchanges.isHolding].
  bool get holdsExchanges => _exchanges.isHolding;

  /// Takes a state written elsewhere — the sidebar pinning this chat — in
  /// place; reloading would dispose a running turn.
  void applyState(ChatState written) =>
      _view.updateChat((chat) => chat.copyWith(state: written));

  /// Retitle in place, for the same reason.
  void applyTitle(String title) => _view.updateChat(
    (chat) => chat.copyWith(state: chat.state.copyWith(title: title)),
  );

  // What is said to the room.

  /// The composer's own path: what it is holding becomes files under the chat
  /// first. Said while a turn runs, it steers that turn unless [queue] asks it
  /// to wait; a `/skill` flagged `invocation: callback` is a [RoomCommand].
  /// [spoken] is a say from voice mode, whose reply is read aloud.
  Future<void> send(
    String text, {
    List<Attachment> attachments = const [],
    bool queue = false,
    bool spoken = false,
  }) => _send(text, attachments: attachments, queue: queue, spoken: spoken);

  /// [send] [text], and the wait for the answer to the say it made, once the
  /// room has it; as with [ask], the first turn to end answers it. Null for a
  /// command, which makes no say of its own to answer, and where nothing was
  /// said: then this completes once nothing holds the floor, so a turn it
  /// queued behind a compaction has opened.
  Future<Future<Answer>?> sendAnswered(String text) async {
    Future<Answer>? answer;
    await _send(text, composed: (say) => answer = _answers.awaiting(say.id));
    if (answer == null) await _floor.free;
    return answer;
  }

  /// [composed] hears the say before it is said, so its answer is awaited
  /// before a turn can end with it.
  Future<void> _send(
    String text, {
    List<Attachment> attachments = const [],
    bool queue = false,
    bool spoken = false,
    void Function(Message say)? composed,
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
    // Disposed meanwhile: nothing would answer a wait [composed] makes.
    if (chat == null || _disposed) return;
    final say = _compose(
      chat,
      text,
      [...files, ?prompt],
      spoken: spoken,
      voiceContext: spoken && _view.isRunning ? _exchanges.take() : const [],
    );
    composed?.call(say);
    await _say(chat, say, steer: !queue);
  }

  /// Says [say], steering the running turn it addresses where [steer] asks and
  /// one takes it.
  Future<void> _say(Chat chat, Message say, {bool steer = true}) async {
    if (steer && _view.isRunning && _steers.offer(_floor.stamped(say))) {
      return;
    }
    // Said first, and [say] takes the last place from any turn to carry on.
    if (!_view.isRunning) unawaited(_exchanges.land());
    await _floor.sayInTurn(chat, say);
  }

  /// Says [message], composed elsewhere, and completes with the reply that
  /// answers it once that reply's turn is over; where it names several
  /// members the first turn to end answers it.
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

  /// Whether [text], sent now, would steer a running turn rather than wait for
  /// it.
  bool steers(String text) {
    final chat = state.chat;
    return chat != null &&
        _steers.turnFor(_floor.stamped(_compose(chat, text, const []))) != null;
  }

  /// See [Steers.queue].
  Future<void> queueSteer(String id) => _steers.queue(id);

  /// See [QueuedSays.steer].
  Future<bool> steerQueued(String id) => _queued.steer(id);

  /// See [Steers.now]: the steer [id] read at the step the turn is on now.
  bool steerNow(String id) => _steers.now(id);

  /// Takes back the say [id], steering or queued, as the composer held it; null
  /// where a turn already has it.
  Future<Draft?> withdrawSay(String id) async =>
      await _steers.withdraw(id) ?? await _queued.withdraw(id);

  /// Remove the say [id], steering or queued, before a turn has it.
  Future<void> removeSay(String id) async {
    await _steers.remove(id);
    await _queued.remove(id);
  }

  // Carrying on, and answering again.

  /// Carries on the turn the chat was cut off in, on the end of the reply
  /// already there.
  Future<void> resume() async {
    await _loading.done;
    if (!await _mayRewrite("resume")) return;
    final chat = state.chat;
    if (chat == null || !chat.unfinished) return;
    // What a turn can be carried on from is a reply; a command's turn is
    // ruled out by its prompt.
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

  /// Carries on the cut-off turn answering [sayId], and completes with its
  /// answer once that turn is over.
  Future<Answer> resumeAnswering(String sayId) async {
    await _loading.done;
    final answer = _answers.awaiting(sayId);
    final stopped = !await _freeUnlessStopped(sayId);
    stopped ? await _endStoppedBefore(sayId) : await resume();
    // Nothing was carried on: the answer is what the log holds.
    if (_turns.answering(sayId) == null) {
      _answers.unanswered(sayId, stopped ? TurnEnd.aborted : null);
    }
    return answer;
  }

  /// The cut-off turn answering [sayId], stopped before it could be carried
  /// on, ends as a stopped turn does, so it is not offered again.
  Future<void> _endStoppedBefore(String sayId) async {
    final reply = replyTo(state.chat?.messages ?? const [], sayId);
    if (reply == null) return;
    _view.updateChat((chat) => chat.copyWith(unfinished: false, cutOff: false));
    await _log.append([
      ChatRecord.turnEnd(messageId: reply.id, reason: TurnEnd.aborted),
    ]);
  }

  /// Waits for the floor to be free; false where a stop for [sayId] came
  /// first, so a parent's stop is not kept waiting on this room's compaction.
  Future<bool> _freeUnlessStopped(String sayId) async {
    while (_floor.isHeld && !_stops.holds(sayId)) {
      await Future.any([_floor.free, _stops.next]);
    }
    return !_stops.holds(sayId);
  }

  /// Resends a message with new text, as another thread beside it; the file
  /// parts come across as they are: the resources are already under this chat,
  /// and branching leaves the message they belong to where it is.
  Future<void> editAndResend(String messageId, String text) async {
    await _loading.done;
    if (!await _mayRewrite("edit")) return;
    final chat = state.chat;
    if (chat == null) return;
    final prompt = chat.promptOf(messageId);
    // A reaction is not text to edit: rebuilt from text it would be lost.
    if (prompt == null || prompt.reaction != null) return;
    await _prompt(text, files: prompt.files.toList(), replacing: prompt);
  }

  /// Runs the turn again, as another thread beside the reply already there;
  /// the prompt is not written a second time.
  Future<void> regenerate(String messageId) async {
    await _loading.done;
    if (!await _mayRewrite("regenerate")) return;
    final chat = state.chat;
    if (chat == null) return;
    final prompt = chat.promptOf(messageId);
    if (prompt == null) return;
    await _openTurn(prompt, replacing: chat.replyOf(messageId));
  }

  /// Whether the thread may be answered again: once the floor is free and
  /// nothing runs. Waits out a compaction, and refuses where a say queued
  /// behind it went first — a paired device's tap, made before it saw either
  /// — or where the room was stopped meanwhile.
  Future<bool> _mayRewrite(String verb) async {
    final sitting = _floor.sitting;
    await _floor.free;
    if (_disposed) return false;
    if (sitting.isStopped) {
      logFailure("chat", "$verb refused in $conversation: stopped meanwhile");
      return false;
    }
    if (!_view.isRunning) return true;
    logFailure("chat", "$verb refused in $conversation: a turn is running");
    return false;
  }

  /// Read the thread beside the one [messageId] is on. [step] is -1 or 1.
  Future<void> stepThread(String messageId, int step) =>
      _threads.step(messageId, step);

  /// Delete the thread [messageId] heads, and everything below it.
  Future<void> deleteThread(String messageId) => _threads.delete(messageId);

  /// See [Compactions.ifFull].
  Future<void> compactIfFull({int? used}) => _compactions.ifFull(used: used);

  /// See [Compactions.retry].
  Future<void> retryCompact() => _compactions.retry();

  /// [Floor.holdWhile]: what is said while [work] runs is queued in view. Then
  /// the wake a report waited with meanwhile, unless the room was stopped
  /// while it held: no wake talks over a stop. A turn the release seats reads
  /// the reports instead. No turn opens while the floor is held, so one
  /// opened since the hold began is that one.
  Future<T> holdFloor<T>(
    Future<T> Function() work, {
    bool compacting = false,
  }) async {
    final sitting = _floor.sitting;
    final opened = _background.opened;
    try {
      return await _floor.holdWhile(work, compacting: compacting);
    } finally {
      void settle() => sitting.isStopped
          ? _background.waiveSince(opened)
          : _background.wakeIfQuiet();
      // A say still landing holds the floor past [work]; not awaited, since
      // an outer hold this one nests in lets go only after it returns.
      _floor.isHeld ? unawaited(_floor.free.then((_) => settle())) : settle();
    }
  }

  // Stopping.

  /// Stops the room as the user does: every running turn ends `aborted`.
  Future<void> abort() => _stopAll(Stop.abort);

  /// Stops the room as the app going away does: every turn is cancelled, so
  /// the chat offers to carry it on.
  Future<void> interrupt() => _stopAll(Stop.interrupt);

  /// Stops the turn answering [sayId] as it begins; where it runs, the room
  /// stops whole.
  Future<void> stopAnswering(String sayId, Stop how) async {
    if (_turns.answering(sayId) != null) return _stopAll(how);
    _stops.hold(sayId, how);
  }

  /// The stops [stopAnswering] holds for turns that have not begun.
  HeldStops get heldStops => _stops;

  /// A stop held for the say [turn] answers stops the room as it begins, as
  /// [stopAnswering] does one that runs. Not awaited: the turn is begun first,
  /// and ends at once.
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
  /// cancelled, then each turn is finished, and what reported meanwhile wakes
  /// nobody.
  /// Post: none of the turns it found is in flight.
  Future<void> _stopAll(Stop how) async {
    final turns = _turns.all;
    // With no turn too: one just off the table may be about to hand off.
    _floor.stop(how);
    Future<void> cancel() => _repo.abort(conversation);
    await _background.stopWhile(() async {
      if (turns.isEmpty) return;
      try {
        await (how == Stop.interrupt
            ? _subAgents.interrupting(cancel)
            : cancel());
      } finally {
        // Where the cancel threw too, or the turns stay seated.
        await Future.wait([for (final turn in turns) turn.finish()]);
      }
    });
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

  /// Says [text] to an idle room and runs the turn it starts; [files] are
  /// already under the chat's `resources/`. [replacing] makes it another
  /// thread beside a prompt already in the conversation, which answers for
  /// itself rather than through the schedule.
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

  /// Says a command's [text] as its own turn: now, or queued behind what runs
  /// or holds the floor, as any say that does not steer.
  Future<void> _sayCommand(String text) async {
    final chat = state.chat;
    if (chat == null) return;
    await _say(chat, _compose(chat, text, const []), steer: false);
  }

  /// Puts [text] on the log as said, with no turn to answer it.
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
    WiredSkill.goal => _work.goal,
    WiredSkill.plan => _work.plan,
  };

  /// A turn for [handle], with its place in the table.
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
      agent: Agent(
        _repo,
        conversation,
        handle,
        goal: () => state.chat?.goal,
        plan: () => state.chat?.planState,
      ),
      answers: answers,
      sitting: _floor.sitting,
      generation: generation,
    );
    _turns.seat(turn);
    _background.turnOpened();
    return turn;
  }

  /// Opens a turn on [prompt] — see [Opening] — and hands it to whoever
  /// answers. The turn takes its seat **before** anything is awaited, so a
  /// sibling settling meanwhile does not read the room as settled.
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

    // Disposed mid-open — a chat moved while a turn was starting.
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

  /// Whether [prompt] is a command that runs [turn] itself.
  bool _commandTakes(Turn turn, Message prompt) {
    if (prompt.role != MessageRole.user) return false;
    final wired = wiredSkillFromText(prompt.plainText);
    return wired != null &&
        _command(wired.skill).opened(turn, prompt, wired.arguments);
  }

  // When a turn is over.

  /// [turn] is over and written down: puts it away and decides what follows.
  /// A turn that ended `done` or at its step limit goes on; one that failed or
  /// was stopped leaves what waited on the log, unsent.
  Future<void> _turnEnded(Turn turn, TurnEnd? reason) async {
    if (_disposed) return;
    final ended = reason == TurnEnd.done || reason == TurnEnd.stepLimit;
    // Before any wait, so what is said from here is not dropped with it.
    if (!ended && !turn.isStopped) _floor.turnFailed();
    // Asked again after each wait: a stop landing meanwhile finds the turn's
    // own end already decided.
    bool goesOn() => ended && !turn.isStopped;
    // What was said to the turn and never read goes after it, landed while the
    // turn still holds the room.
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

  /// How a sub-session's turn ended, told to the chat that started it; only a
  /// turn that chat's agent opened wakes it.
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
  void goalMoved(Turn turn, GoalEvent event) => _room._work.goalMoved(
    event,
    after: turn.replyId,
    afterParts: turn.parts.length,
  );

  @override
  void planMoved(Turn turn, PlanEvent event) => _room._work.planMoved(
    event,
    after: turn.replyId,
    afterParts: turn.parts.length,
  );

  @override
  Future<void> ended(Turn turn, TurnEnd? reason) =>
      _room._turnEnded(turn, reason);
}
