import "dart:async";

import "package:collection/collection.dart";
import "package:uuid/uuid.dart";

import "../agent_backend.dart";
import "../answer.dart";
import "../background_report.dart";
import "../chat_log.dart";
import "../chat_repository.dart";
import "../goal.dart";
import "../integration_request.dart";
import "../log.dart";
import "../models.dart";
import "../prompt_library.dart" show nameOf;
import "../reaction.dart";
import "../reply_suggestions.dart";
import "../sub_agent_log.dart" show replyTo;
import "../sub_agents.dart";
import "../wired_skill.dart";
import "agent.dart";
import "asks.dart";
import "background.dart";
import "compaction.dart";
import "floor.dart";
import "goals.dart";
import "opening.dart";
import "reacting.dart";
import "room_command.dart";
import "room_host.dart";
import "room_log.dart";
import "room_state.dart";
import "room_view.dart";
import "roster.dart";
import "steering.dart";
import "thread_changes.dart";
import "turn.dart";
import "turn_waits.dart";

export "room_host.dart";
export "turn.dart" show Backoff, RetryPolicy, Stop, exponentialBackoff;

/// A conversation is a room: a chat, with the user and its participants —
/// Athena alone, or with Omada on every agent of the project's library — or
/// a sub-agent's, with the conversation that started it in the user's place.
/// One engine for both: a sub-agent is steered, queued, retried and carried
/// on the way a chat is.
///
/// The room is who decides: what a say becomes — a steer, a turn now, a turn
/// later — who answers it, and what follows when a turn ends. What it decides
/// with is each a piece of its own: [Turn] runs one participant's turn to its
/// end, [Schedule] holds the order of speaking, [Roster] says who a message
/// addresses, and [Goals], [Compaction], [ThreadChanges] and [Background]
/// each own the one thing they are named for. See "The room and its
/// participants" in `packages/entoli_core/lib/model/room/AGENTS.md`.
///
/// Invariants:
/// - An agent has at most one turn in flight.
/// - `state.isRunning` is false only where no turn is in flight.
/// - A message's `addressees` is stamped once, where it is written, and the
///   room schedules off the stamp rather than re-reading the text.
class ChatRoom {
  ChatRoom(this.conversation, this._repo, this._host) {
    _ready = _load();
    _background = Background(
      conversation,
      _repo,
      _subAgents,
      _view,
      loaded: _ready,
      note: _callEvent,
      wake: (notification) => _prompt(notification, sender: MessageSender.app),
    );
    // Not from the constructor itself: the holder is still building on this
    // call. A report posted while no room was open is heard once this one is.
    unawaited(
      _ready.then((_) {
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
  static const _uuid = Uuid();

  late final RoomView _view = RoomView(_host.stateChanged);
  late final RoomLog _log = RoomLog(_repo, conversation);
  late final ChatSubAgents _subAgents = _host.subAgents;
  late final Background _background;
  late final ThreadChanges _threads = ThreadChanges(_view, _repo);
  late final Goals _goals = Goals(
    _view,
    _log,
    say: _prompt,
    note: (text) => _floor.land([_composeSay(text, const [])]),
  );
  late final Compaction _compaction = Compaction(
    _view,
    _repo,
    conversation,
    _threads,
    lead: (chat) => _roster(chat).lead,
    open: _openTurn,
  );

  final Turns _turns = Turns();
  final Asks _asks = Asks();
  late final Floor _floor = Floor(
    _view,
    _log,
    _turns,
    _host.settings,
    open: _openTurn,
  );
  late final Steering _steering = Steering(
    _view,
    _repo,
    chatId,
    _turns,
    _floor,
    _host.settings,
  );
  late final Reacting _reactions = Reacting(
    _view,
    _log,
    _floor,
    newId: _uuid.v4,
  );
  late final TurnWaits _waits = TurnWaits(
    _view,
    _repo,
    chatId,
    _subAgents,
    _turns,
  );
  late final TurnRoom _turnsRoom = _TurnsRoom(this);

  /// The room as the page reads it.
  ChatViewState get state => _view.state;

  bool _loaded = false;
  bool get _disposed => _view.isClosed;

  /// The first read of the chat off disk. **Anything that drives a turn waits
  /// on it**: a room is built the moment something asks for it and driven in
  /// the same breath, and a turn started before this lands finds no chat and
  /// silently does nothing.
  late final Future<void> _ready;

  /// Completes once the conversation is read, so [state] holds it.
  Future<void> get loaded => _ready;

  Future<void> _load() async {
    try {
      final chat = await _repo.openConversation(conversation);
      if (!_disposed) _view.show(state.copyWith(chat: chat));
    } catch (e) {
      // Deleted under us — swept for its TTL, or removed on a paired device.
      // Left unsaid the page keeps a spinner up with nothing behind it.
      logFailure("chat", "could not open $conversation", e);
    }
    _loaded = true;
  }

  /// Forget the chat: it was deleted, and a room that outlived its page must
  /// not re-open it from memory.
  void reset() => _view.show(ChatViewState());

  /// The holder is gone: running turns stop being listened to, nothing the
  /// room still has in flight reaches it, and its card states are written
  /// and let go.
  void dispose() {
    _view.close();
    _floor.clear();
    _asks.close();
    if (conversation.isChat) unawaited(_repo.cards.unload(chatId));
    _background.dispose();
    for (final turn in _turns.all) {
      turn.dispose();
    }
  }

  /// Completes with the last [TurnEnd] when every turn in flight now is over.
  /// A caller that starts a turn through [send] or [resume] and needs to know
  /// when it is done — the trigger runner, a voice handover — awaits this.
  /// Null where nothing is running.
  Future<TurnEnd?>? get turnDone => _turns.done;

  Roster _roster(Chat chat) => _host.settings.roster(chat.state.project);

  List<Message> get _thread => state.chat?.messages ?? const [];

  /// The text of the newest message: a running turn's reply, while it is the
  /// only turn.
  String get replyText => state.chat?.messages.lastOrNull?.plainText ?? "";

  /// A report waits to wake the agent: the room has to stay open to hear it.
  bool get owesAWake => _background.owesAWake;

  /// Take a state written elsewhere — the sidebar pinning this chat — in
  /// place. Reloading instead would dispose a running turn.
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
  /// [spoken] is a say from voice mode, whose reply is read aloud.
  Future<void> send(
    String text, {
    List<Attachment> attachments = const [],
    bool queue = false,
    bool spoken = false,
  }) async {
    await _ready;
    if (state.chat == null) return;
    if (wiredSkillFromText(text) case (:final skill, :final arguments)) {
      return _command(skill).sent(arguments);
    }
    final files = await _repo.saveAttachments(chatId, attachments);
    if (!state.isRunning) {
      return _prompt(text, files: files, spoken: spoken);
    }
    final say = _composeSay(text, files, spoken: spoken);
    if (queue || !_steering.offer(say)) await _floor.sayLater(say);
  }

  /// Say [message], composed elsewhere — what the conversation that started
  /// a sub-agent tells it — and complete with the reply that answers it once
  /// that reply's turn is over. It steers the turn under way where there is
  /// one and opens one where there is not. Nothing answers it where the room
  /// was stopped first.
  Future<Answer> ask(Message message) async {
    await _ready;
    final chat = state.chat;
    if (chat == null) return const Answer.none();
    final answer = _asks.awaiting(message.id);
    final say = _floor.stamped(message);
    if (!state.isRunning) {
      await _floor.sayNow(chat, say);
    } else if (!_steering.offer(say)) {
      await _floor.sayLater(say);
    }
    return answer;
  }

  /// [say], asked of this idle conversation, taken back before its turn:
  /// written down unread by the model, or its cut-off answer closed as
  /// stopped, so nothing carries it on. The room's copy changes before the
  /// write is awaited, so a turn starting meanwhile follows it.
  Future<void> withdraw(Message say) async {
    await _ready;
    final chat = state.chat;
    if (chat == null || state.isRunning) return;
    final last = chat.messages.lastOrNull;
    if (chat.unfinished &&
        last != null &&
        replyTo(chat.messages, say.id) == last) {
      _view.updateChat((c) => c.copyWith(unfinished: false, cutOff: false));
      await _log.append([
        ChatRecord.turnEnd(messageId: last.id, reason: TurnEnd.aborted),
      ]);
    } else if (!chat.messages.any((m) => m.id == say.id)) {
      final taken = say.copyWith(retraction: Retraction.beforeItsTurn);
      _view.updateChat((c) => c.copyWith(messages: [...c.messages, taken]));
      await _log.append([
        ...recordsOf([say]),
        RetractRecord(messageId: say.id, retraction: Retraction.beforeItsTurn),
      ]);
    }
  }

  /// See [Reacting.toggle].
  Future<void> react(String messageId, Reaction reaction) async {
    await _ready;
    await _reactions.toggle(messageId, reaction);
  }

  /// Says the user's [answer] to the integration request [requestId] as the
  /// app's notification, routed like a reaction to the agent that asked. The
  /// turn that asked has ended, so this starts one. A request is answered
  /// once: a second answer says nothing.
  Future<void> answerIntegration(
    String requestId,
    IntegrationAnswer answer,
  ) async {
    await _ready;
    final chat = state.chat;
    if (chat == null || integrationAnswered(chat.messages, requestId)) return;
    final found = integrationRequest(chat.messages, requestId);
    if (found == null) return;
    final (reply, request) = found;
    final notice = _repo.composeUserPrompt(
      integrationAnswerNotification(request.label, answer),
      project: chat.state.project,
    );
    await _floor.sayInTurn(
      chat,
      notice.copyWith(
        parts: [
          ...notice.parts,
          MessagePart.integrationAnswer(
            requestId: requestId,
            author: reply.author,
            answer: answer,
          ),
        ],
      ),
    );
  }

  /// Moves the dynamic card on call [callId]'s result to [to], or back to
  /// the data it was shown with where [to] is null, in `sm.json`. The agent
  /// is not told.
  Future<void> setCardState(String callId, Map<String, dynamic>? to) async {
    await _ready;
    if (_disposed || state.chat == null) return;
    final next = await _repo.cards.move(chatId, callId, to);
    if (next == null) {
      logFailure(
        "cards",
        "$callId's state would put sm.json over "
            "${CardStates.maxBytes ~/ 1024} KB",
      );
      return;
    }
    if (!_disposed) _view.updateChat((c) => c.copyWith(cardStates: next));
  }

  /// Keep [suggested] under its answer.
  Future<void> suggest(SuggestedReplies suggested) => _callEvent(
    suggested.answerId,
    SuggestedReplies.eventKind,
    suggested.toJson(),
  );

  // Steering a running turn.

  /// Whether [text], sent now, would steer a running turn rather than wait
  /// for it: the composer asks, to offer the choice only where there is one.
  bool steers(String text) =>
      _steering.turnFor(_composeSay(text, const [])) != null;

  /// See [Steering.queue].
  Future<void> queueSteer(String id) => _steering.queue(id);

  /// See [Steering.withdraw].
  Future<Draft?> withdrawSteer(String id) => _steering.withdraw(id);

  // Carrying on, and answering again.

  /// Carry on the turn the chat was cut off in: what this produces goes on
  /// the end of the reply already there, by whoever wrote it.
  Future<void> resume() async {
    await _ready;
    final chat = state.chat;
    if (chat == null || state.isRunning || !chat.unfinished) return;
    // What a turn can be carried on from is a reply; a command's turn is
    // ruled out by its prompt, in `endsUnfinished`.
    final at = chat.messages.lastIndexWhere(
      (m) => m.role == MessageRole.assistant,
    );
    if (at < 0) return;
    final reply = chat.messages[at];
    final turn = _seat(
      reply.id,
      nameOf(reply.author)!,
      answers: at > 0 ? chat.messages[at - 1].id : null,
    );
    _stopIfHeld(turn);
    await turn.carryOn();
  }

  /// Carry on the cut-off turn answering the say named [sayId], and complete
  /// with its answer once that turn is over: what a sub-agent carried on
  /// after a restart owes its caller.
  Future<Answer> resumeAnswering(String sayId) async {
    await _ready;
    final answer = _asks.awaiting(sayId);
    await resume();
    // Nothing was carried on: the answer is what the log holds, unfinished.
    if (!state.isRunning) {
      final reply = replyTo(state.chat?.messages ?? const [], sayId);
      _asks.answer(sayId, Answer(reply, null));
    }
    return answer;
  }

  /// Resend a message with new text, as another thread beside it. The file
  /// parts come across as they are: the resources are already under this
  /// chat, and branching leaves the message they belong to where it is.
  Future<void> editAndResend(String messageId, String text) async {
    final chat = state.chat;
    if (chat == null || state.isRunning) return;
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
    final chat = state.chat;
    if (chat == null || state.isRunning) return;
    final prompt = chat.promptOf(messageId);
    if (prompt == null) return;
    await _openTurn(prompt, replacing: chat.replyOf(messageId));
  }

  /// Read the thread beside the one [messageId] is on. [step] is -1 or 1.
  Future<void> stepThread(String messageId, int step) =>
      _threads.step(messageId, step);

  /// Delete the thread [messageId] heads, and everything below it.
  Future<void> deleteThread(String messageId) => _threads.delete(messageId);

  /// See [Compaction.ifFull].
  Future<void> compactIfFull({int? used}) => _compaction.ifFull(used: used);

  // Stopping.

  /// Stop the round as the user does: every running turn ends `aborted`, and
  /// what was waiting to be said is dropped.
  Future<void> abort() => _stopAll(Stop.abort);

  /// Stop the round without ending it — the app going away: every turn is
  /// cancelled and its log left open, so the chat offers to carry it on.
  Future<void> interrupt() => _stopAll(Stop.interrupt);

  /// Stop the turn answering [sayId]: now where it runs, or as it begins
  /// where it has not.
  Future<void> stopAnswering(String sayId, Stop how) async {
    if (_turns.answering(sayId) != null) return _stopAll(how);
    _asks.holdStop(sayId, how);
  }

  /// Whether a stop waits for the turn answering [sayId].
  bool holdsStop(String sayId) => _asks.holdsStop(sayId);

  /// Completes as the next stop is held: a caller waiting on something else
  /// before it asks looks again.
  Future<void> get stopHeld => _asks.stopHeld;

  /// The stop held for [sayId], dropped: its wait is over.
  void dropStop(String sayId) => _asks.takeStop(sayId);

  /// The round stops whole: every running turn is marked before the agent is
  /// cancelled, then each is finished.
  ///
  /// Post: no turn is in flight.
  Future<void> _stopAll(Stop how) async {
    final turns = _turns.all;
    if (turns.isEmpty) return;
    for (final turn in turns) {
      turn.stop(how);
    }
    Future<void> cancel() => _repo.abort(conversation);
    await (how == Stop.interrupt ? _subAgents.interrupting(cancel) : cancel());
    await Future.wait([for (final turn in turns) turn.finish()]);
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
    bool spoken = false,
    MessageSender? sender,
  }) async {
    final chat = state.chat;
    if (chat == null || state.isRunning) return;
    final say = _repo.composeUserPrompt(
      text,
      project: chat.state.project,
      files: files,
      spoken: spoken,
      sender: sender,
    );
    if (replacing != null) return _openTurn(say, replacing: replacing);
    await _floor.sayNow(chat, say);
  }

  /// A say composed while the room runs, its routing stamped as it lands.
  Message _composeSay(
    String text,
    List<MessagePart> files, {
    bool spoken = false,
  }) => _floor.stamped(
    _repo.composeUserPrompt(
      text,
      project: state.chat?.state.project,
      files: files,
      spoken: spoken,
    ),
  );

  /// An event about the call [id] arriving after its turn — a job's end, the
  /// replies suggested under an answer: on the log through the room's queue,
  /// and on the chat on screen. Done once the log has it.
  Future<void> _callEvent(
    String id,
    String kind,
    Map<String, dynamic> data,
  ) async {
    final written = _log.append([
      ChatRecord.callEvent(callId: id, kind: kind, data: data),
    ]);
    // After the load, which may have read the log before this line landed.
    if (!_loaded) await _ready;
    if (!_disposed) {
      _view.updateChat(
        (chat) => chat.copyWith(
          callEvents: withCallEvent(chat.callEvents, id, kind, data),
        ),
      );
    }
    await written;
  }

  // Opening a turn.

  RoomCommand _command(WiredSkill skill) => switch (skill) {
    WiredSkill.compact => _compaction,
    WiredSkill.goal => _goals,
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
      _turnsRoom,
      replyId: replyId,
      agent: Agent(_repo, conversation, handle, goal: () => state.chat?.goal),
      answers: answers,
      generation: generation,
    );
    _turns.seat(turn);
    return turn;
  }

  /// A stop held for the say [turn] answers is the turn's before its model
  /// is asked.
  void _stopIfHeld(Turn turn) {
    if (_asks.takeStop(turn.answers) case final how?) turn.stop(how);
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
    final roster = _roster(chat);
    final opening = Opening.of(
      chat,
      prompt,
      roster: roster,
      newId: _uuid.v4,
      replacing: replacing,
      member: member,
    );
    if (opening == null) return;
    _view.show(
      state.copyWith(
        chat: opening.chat,
        isRunning: true,
        clearRetry: true,
        clearStatus: true,
        // An automatic compaction's failure is about the conversation as it
        // stood; the next turn's settle is the next try.
        clearCompactFailure: true,
      ),
    );
    final turn = _seat(
      opening.reply.id,
      opening.answerer,
      answers: opening.say.id,
      generation: generation,
    );
    // A sub-agent's room borrows its chat's state, and never writes it. What
    // the save returns carries the TTL anchor it resolved, and is kept.
    final saving = conversation.isChat
        ? _repo.saveState(opening.chat.state)
        : null;
    final written = turn.open(opening.records, after: saving);
    if (saving != null) applyState(await saving);
    await written;
    // Only the first message names the chat.
    if (chat.messages.isEmpty) _host.firstSaid(prompt.plainText);

    // Disposed mid-open — a chat moved while a turn was starting. The move
    // aborted whatever was running, so this turn never starts.
    if (_disposed) return;
    if (_commandTakes(turn, prompt)) return;
    // Stopped while it was being written down: the stop has ended it.
    if (turn.isStopped) return;
    _stopIfHeld(turn);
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
  /// A round that goes on — the turn ended `done`, or at its step limit —
  /// says next what was said meanwhile, then hands off to whoever its replies
  /// named. One that was stopped, failed or interrupted is over: what was
  /// waiting stays on the log, unsent.
  Future<void> _turnEnded(Turn turn, TurnEnd? reason) async {
    if (_disposed) return;
    final goesOn = reason == TurnEnd.done || reason == TurnEnd.stepLimit;
    // What was said to the turn and never read goes after it. Landed while
    // the turn still holds the room, so a send racing this queues behind it.
    final unread = _steering.close(turn);
    if (unread.isNotEmpty) {
      await (goesOn ? _floor.queue(unread) : _floor.land(unread));
      if (_disposed) return;
    }
    _turns.leave(turn);
    _floor.left(turn);
    _view.turnOver(turn.replyId, reason, quiet: _turns.isEmpty);
    turn.over(reason);
    _tellParent(turn, reason);
    await _host.turnEnded(reason, turn.errorLine);
    // Let go meanwhile: its holder's settings are gone with it.
    if (_disposed) return;
    if (!goesOn) {
      _floor.clear();
      _asks.turnOver(_thread, turn.replyId, reason);
      // An interruption leaves its questions open, as it leaves its turns.
      if (reason != null) {
        _asks.roundStopped(
          _thread,
          reason,
          answering: (replyId) => _turns[replyId] != null,
        );
      }
      return;
    }
    // The user's own words dispatch ahead of the agents': handoffs read the
    // room at the settle below. Not awaited — the settle asks for its own
    // pass, which this one's completion would only have it wait for.
    unawaited(_floor.dispatchUnlessWaveRuns());
    // After the dispatch, so a say it just ran reads as a running room, and
    // before the asker hears, so whoever asks next finds the compaction.
    if (reason == TurnEnd.done) _host.settledDone();
    _asks.turnOver(_thread, turn.replyId, reason);
    await _floor.settle(reason == TurnEnd.done ? turn.replyId : null);
    // After the settle, whose handoffs are the room's own next turns: a wake
    // waits behind them rather than talking over them.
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
final class _TurnsRoom implements TurnRoom {
  _TurnsRoom(this._room);

  final ChatRoom _room;

  @override
  RoomView get view => _room._view;

  @override
  RoomLog get log => _room._log;

  @override
  RetryPolicy get retry => _room._host.settings.retry;

  /// The roster's read of the parts the reply ends on, sigils on.
  @override
  List<String> routeOf(Turn turn) {
    final chat = _room.state.chat;
    final reply = chat?.messages.firstWhereOrNull((m) => m.id == turn.replyId);
    if (chat == null || reply == null) return const [];
    return _room._roster(chat).addressees(reply.copyWith(parts: turn.parts));
  }

  @override
  void steerRead(Turn turn) => _room._steering.show();

  @override
  void goalMoved(Turn turn, GoalEvent event) =>
      _room._goals.moved(event, after: turn.replyId);

  @override
  Future<void> ended(Turn turn, TurnEnd? reason) =>
      _room._turnEnded(turn, reason);
}
