import "dart:async";

import "package:collection/collection.dart";
import "package:uuid/uuid.dart";

import "../l10n/translation.dart";
import "../log.dart";
import "../agent_backend.dart";
import "../delegation.dart" show waitsOn;
import "../answer.dart";
import "../chat_log.dart";
import "../chat_repository.dart";
import "../goal.dart";
import "../models.dart";
import "../background_report.dart";
import "../sub_agent_log.dart" show replyTo;
import "../reply_suggestions.dart";
import "../shell_job.dart" show ChatShellJobs, ShellJob;
import "../sub_agents.dart";
import "../project_settings.dart" show OmadaOrdering;
import "../prompt_library.dart" show nameOf;
import "../integration_request.dart";
import "../reaction.dart";
import "../todo_reminder.dart";
import "../turn_recorder.dart";
import "../wired_skill.dart";
import "agent.dart";
import "room_state.dart";
import "roster.dart";
import "schedule.dart";

/// The wait before automatic retry round [round] (from 0): 1s doubling to a
/// 30s cap, cut short when [stopped] completes — the user pressing stop — so
/// no timer outlives the turn it was for. A variable so a test can hold a
/// round or skip its wait, since a real backoff is a bet on the clock. The
/// room races it against the stop as well, so a wait that ignores [stopped]
/// still cannot hold a stop.
Future<void> Function(int round, Future<void> stopped) retryWait = _backoff;

Future<void> _backoff(int round, Future<void> stopped) {
  final waited = Completer<void>();
  final timer = Timer(
    Duration(seconds: (1 << round).clamp(1, 30)),
    waited.complete,
  );
  stopped.whenComplete(() {
    timer.cancel();
    if (!waited.isCompleted) waited.complete();
  });
  return waited.future;
}

/// What a room needs of whoever holds it: the settings it reads at each use,
/// where its state goes, and the services that are not the room's own —
/// naming the chat, saying a failure out loud, compacting a grown session.
/// `ChatController` is the one host; a test can be another.
abstract interface class RoomHost {
  /// Who [project]'s room can address, read fresh at each use.
  Roster roster(String? project);

  OmadaOrdering ordering(String? project);

  /// How many agent-to-agent waves a round may run.
  int maxGenerations(String? project);

  /// How many automatic rounds a retryable failure gets.
  int get turnRetries;

  /// The room's state changed; [state] is the whole of it.
  void stateChanged(ChatViewState state);

  /// The chat's first prompt was said. Nothing waits on the answer.
  void firstSaid(String text);

  /// A turn has truly ended — awaited before the room settles.
  Future<void> turnEnded(TurnEnd? reason, String errorLine);

  /// A turn ended `done` and the room has dispatched what was said meanwhile.
  /// Nothing waits on the answer.
  void settledDone();

  /// The sub-agents this room's conversation started, at work.
  ChatSubAgents get subAgents;

  /// Post [report] to [to], opening its room where it is a chat the report
  /// wakes; nothing where [to]'s chat is gone.
  void report(ConversationRef to, BackgroundReport report);
}

/// A conversation is a room: a chat, with the user and its participants —
/// Athena alone, or with Omada on every agent of the project's library — or
/// a sub-agent's, with the conversation that started it in the user's place.
/// One engine for both: a sub-agent is steered, queued, retried and carried
/// on the way a chat is. This owns everything about it that is not
/// Riverpod's: the turns in flight, what was said while they ran, the order
/// of speaking, and the log they all append to. See "The room and its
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
    _jobs?.jobs.addListener(_backgroundChanged);
    _subAgents.running.addListener(_backgroundChanged);
    _subAgents.approvals.addListener(_subAgentsAsked);
    _reports = _inbox.posted.listen(_reported);
    // Not from here: the holder is still building on this call. A report
    // posted while no room was open is heard once this one is.
    unawaited(
      _ready.then((_) {
        _backgroundChanged();
        _wakeForUnheard();
        if (state.chat case final chat?) {
          unawaited(_subAgents.carryOnBackground(chat.messages));
        }
      }),
    );
  }

  /// Null in a sub-agent's room, whose commands run one-shot.
  late final ChatShellJobs? _jobs = conversation.isChat
      ? _repo.jobsOf(chatId)
      : null;
  late final ChatSubAgents _subAgents = _host.subAgents;
  late final ChatInbox _inbox = _repo.inboxOf(conversation);
  late final StreamSubscription<void> _reports;

  /// Where the approvals the sub-agents ask for sit among the turns'.
  static const _subAgentsAsking = "sub-agents";

  void _subAgentsAsked() {
    if (_disposed) return;
    final asked = _subAgents.approvals.value;
    _view = state.copyWith(
      approvals: {
        ..._withoutTurn(state.approvals, _subAgentsAsking),
        if (asked.isNotEmpty) _subAgentsAsking: asked,
      },
    );
  }

  void _backgroundChanged() {
    if (_disposed) return;
    _view = state.copyWith(
      runningJobs: {
        for (final job in _jobs?.jobs.value ?? const <ShellJob>[])
          job.callId: job,
      },
      runningSubAgents: {
        for (final agent in _subAgents.running.value) agent.id: agent,
      },
    );
  }

  /// Something a turn left running is over, likely between turns. A job's
  /// end is also kept on the log and on the chat on screen — at once, ahead
  /// of the backend dropping it from its list, so it is never read as neither
  /// running nor ended.
  Future<void> _reported(BackgroundReport report) async {
    if (report case JobReport(:final callId, :final end)) {
      // On screen as ended before the wake's turn reads it.
      await _lateEvent(callId, jobEndedEvent, end.toJson());
    } else if (!_loaded) {
      await _ready;
    }
    _wakeForUnheard();
  }

  /// Keep [suggested] under its answer.
  Future<void> suggest(SuggestedReplies suggested) => _lateEvent(
    suggested.answerId,
    SuggestedReplies.eventKind,
    suggested.toJson(),
  );

  /// An event about [id] arriving after its turn: on the log through the one
  /// queue every turn's writes take, and on the chat on screen. Done once
  /// the log has it.
  Future<void> _lateEvent(
    String id,
    String kind,
    Map<String, dynamic> data,
  ) async {
    final written = _append([
      ChatRecord.callEvent(callId: id, kind: kind, data: data),
    ]);
    // After the load, which may have read the log before this line landed.
    if (!_loaded) await _ready;
    final chat = state.chat;
    if (!_disposed && chat != null) {
      _view = state.copyWith(
        chat: chat.copyWith(
          callEvents: withCallEvent(chat.callEvents, id, kind, data),
        ),
      );
    }
    await written;
  }

  /// Tell the agent what it left running came to, where nothing else will:
  /// a turn running now reads the report on its next tool result, but
  /// between turns nothing came — the agent said "it's building" and the
  /// build failed with nobody looking. So the report starts a turn of its
  /// own, said as the app's notification. One that says nothing
  /// ([BackgroundReport.notification] null: a job stopped, a sub-agent
  /// stopped) wakes nobody, and one report is one wake, so a watcher that
  /// keeps dying cannot loop.
  ///
  /// A report that lands while a turn runs is left in the inbox, unheard:
  /// that turn may make no call after it — its last reply already being
  /// written — and then nothing would ever have said it. [_wakeForUnheard]
  /// asks once the turn is over.
  Future<void> _wake(BackgroundReport report) async {
    _inbox.told(report);
    await _prompt(report.notification!, sender: MessageSender.app);
  }

  /// How many turns reports may start before the user says something: what
  /// stops two conversations, or an agent and its own background work,
  /// waking each other for ever. Past it a report waits, read at the next
  /// step of the turn the user starts.
  static const maxWakesInARow = 25;

  /// The wakes since anyone else last said something here, read off the
  /// log so a room let go and opened again counts on from where it was.
  int get _wakesSinceUser {
    var wakes = 0;
    for (final message in (state.chat?.messages ?? const []).reversed) {
      if (message.role != MessageRole.user) continue;
      if (message.sender != MessageSender.app) break;
      wakes++;
    }
    return wakes;
  }

  /// A report waits to wake the agent: the room has to stay open to hear it.
  bool get owesAWake => _nextWake != null;

  /// The first report the agent has not heard — no call carried its note —
  /// and that may wake it. Only a chat wakes: a sub-agent woken would answer
  /// nobody, and what it was told waits for its next step. Nor does one whose
  /// turn was cut off: a wake would end it, and the report waits for the turn
  /// Continue carries on. One that gave up still wakes.
  BackgroundReport? get _nextWake =>
      !conversation.isChat ||
          (state.chat?.cutOff ?? false) ||
          _wakesSinceUser >= maxWakesInARow
      ? null
      : _inbox.unheard.firstWhereOrNull((r) => r.notification != null);

  /// Wake the agent for [_nextWake], now the room is quiet. The rest wait
  /// for the end of that turn, which asks again; any its calls read are
  /// heard by then.
  void _wakeForUnheard() {
    if (state.isRunning || _disposed) return;
    if (_nextWake case final next?) unawaited(_wake(next));
  }

  bool _loaded = false;

  final ConversationRef conversation;
  String get chatId => conversation.chatId;
  final ChatRepository _repo;
  final RoomHost _host;
  final _uuid = const Uuid();

  ChatViewState _state = ChatViewState();

  /// The room as the page reads it.
  ChatViewState get state => _state;
  set _view(ChatViewState next) {
    _state = next;
    if (!_disposed) _host.stateChanged(next);
  }

  /// Forget the chat: it was deleted, and a room that outlived its page must
  /// not re-open it from memory.
  void reset() => _view = ChatViewState();

  bool _disposed = false;

  /// The holder is gone: running turns stop being listened to, and nothing
  /// the room still has in flight reaches it, and its card states are written
  /// and let go.
  void dispose() {
    _disposed = true;
    _schedule.clear();
    _asks.close();
    if (conversation.isChat) unawaited(_repo.cards.unload(chatId));
    _jobs?.jobs.removeListener(_backgroundChanged);
    _subAgents.running.removeListener(_backgroundChanged);
    _subAgents.approvals.removeListener(_subAgentsAsked);
    unawaited(_reports.cancel());
    for (final turn in _turns.values) {
      turn.sub?.cancel();
      turn.recorder.dispose();
    }
  }

  /// The live turns, keyed by the reply each writes. The table is what lets a
  /// second turn run beside the first without its recorder, its retry state
  /// or its interrupt reaching across — see [_RunningTurn].
  final Map<String, _RunningTurn> _turns = {};

  final Schedule _schedule = Schedule();

  /// Every recorder's writes funnel through one queue, so two turns appending
  /// to the same log cannot interleave lines. One turn serialises through its
  /// own recorder already; the funnel is for the room with more than one.
  Future<void>? _appendQueue;

  /// Appends [records] to this chat's log behind every append before it.
  Future<void> _append(List<ChatRecord> records) {
    final queued = _appendQueue;
    return _appendQueue =
        (queued == null
                ? Future<void>.sync(() => _repo.appendTo(conversation, records))
                : queued.then((_) => _repo.appendTo(conversation, records)))
            .catchError((Object e) {
              // A failed line must not wedge the queue; the lost records get a line.
              logFailure("chat", "could not append to $conversation", e);
            });
  }

  /// A participant, reading the goal off this room's copy of the log — the
  /// one the goal records land in as they are written.
  Agent _agent(String handle) =>
      Agent(_repo, conversation, handle, goal: () => state.chat?.goal);

  Roster _roster(Chat chat) => _host.roster(chat.state.project);

  /// Open a turn: its recorder, its completer, and its place in the table.
  ///
  /// Pre: [agent] has no turn in flight.
  _RunningTurn _openTurnEntry(
    String replyId,
    Agent agent, {
    required String? answers,
  }) {
    assert(
      !_turns.values.any((t) => t.agent.handle == agent.handle),
      "an agent has at most one turn in flight",
    );
    final turn = _RunningTurn(
      replyId: replyId,
      agent: agent,
      answers: answers,
      done: Completer<TurnEnd?>(),
    );
    turn.recorder = TurnRecorder(
      append: _append,
      onParts: (parts) => _writeReply(turn, parts),
    );
    turn.recorder.open(replyId);
    _turns[replyId] = turn;
    return turn;
  }

  /// Completes with the last [TurnEnd] when every turn in flight now is over
  /// — a fan-out settles as one. A caller that starts a turn through [send]
  /// or [resume] and needs to know when it is done — the reminder runner, a
  /// voice handover — awaits this. Null where nothing is running.
  Future<TurnEnd?>? get turnDone {
    if (_turns.isEmpty) return null;
    return Future.wait([
      for (final turn in _turns.values) turn.done.future,
    ]).then((ends) => ends.lastOrNull);
  }

  /// The first read of the chat off disk. **Anything that drives a turn waits
  /// on it**, because a room is built the moment something asks for it and
  /// driven in the same breath — `createChat` sends the first message,
  /// `RemoteTurnDriver` hands over a peer's — and a turn started before this
  /// lands finds no chat and silently does nothing.
  late final Future<void> _ready;

  /// Completes once the conversation is read, so [state] holds it.
  Future<void> get loaded => _ready;

  /// The reply being written. It is always the last message of a running turn.
  Message? get _reply {
    final messages = state.chat?.messages;
    return messages == null || messages.isEmpty ? null : messages.last;
  }

  String get replyText => _reply?.plainText ?? "";

  /// Fold [parts] into the message [turn] is writing, by id rather than by
  /// position: the last message is the running turn's only while it is the
  /// only turn, and a second reply growing beside it is not patched by
  /// coincidence.
  void _writeReply(_RunningTurn turn, List<MessagePart> parts) =>
      _updateMessage(turn.replyId, (m) => m.copyWith(parts: parts));

  /// Change the message [id] in the chat as it is now — read after whatever
  /// was awaited, so what changed in flight is not reverted.
  void _updateMessage(String id, Message Function(Message) change) {
    final chat = state.chat;
    if (chat == null) return;
    final at = chat.messages.indexWhere((m) => m.id == id);
    if (at < 0) return;
    final messages = List<Message>.from(chat.messages);
    messages[at] = change(messages[at]);
    _view = state.copyWith(chat: chat.copyWith(messages: messages));
  }

  /// Take a state written elsewhere — the sidebar pinning this chat — in place.
  /// Reloading instead would dispose a running turn. Nothing to do where the
  /// chat is not loaded yet: it reads the same write off disk.
  void applyState(ChatState written) {
    final chat = state.chat;
    if (chat == null) return;
    _view = state.copyWith(chat: chat.copyWith(state: written));
  }

  /// Retitle in place, for the same reason.
  void applyTitle(String title) {
    final chat = state.chat;
    if (chat == null) return;
    applyState(chat.state.copyWith(title: title));
  }

  Future<void> _load() async {
    try {
      final chat = await _repo.openConversation(conversation);
      if (!_disposed) _view = state.copyWith(chat: chat);
    } catch (e) {
      // Deleted under us — swept for its TTL, or removed on a paired device.
      // Left unsaid the page keeps a spinner up with nothing behind it.
      logFailure("chat", "could not open $conversation", e);
    }
    _loaded = true;
  }

  /// The composer's own path: what it is holding becomes files under the chat
  /// before anything else, since from here on a prompt is its parts. Said
  /// while a turn runs, it steers that turn — read at its next step — unless
  /// [queue] asks for it to wait, or no running turn is its addressee's; a
  /// queued say is appended to the log as it stands and dispatched when the
  /// room settles — the log is the queue.
  ///
  /// A `/skill` flagged `invocation: callback` never reaches here as a prompt:
  /// it is checked before the room's guards, the way the `!` shell bypass is,
  /// and refused while a turn runs rather than queued — a callback mid-turn
  /// is the session the turn is rewriting underneath it. Where it is checked
  /// after that, the turn it runs goes through the room's machinery like any
  /// other, so the spinner, Stop and the composer's rules hold.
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
    final wired = wiredSkillFromText(text);
    if (wired != null) {
      switch (wired.skill) {
        case WiredSkill.compact:
          if (state.isRunning) {
            _view = state.copyWith(
              status: englishWords.transcript.waitBeforeCompacting,
            );
            return;
          }
          await _promptCompacting(wired.arguments);
        case WiredSkill.goal:
          await _goalCommand(goalCommandOf(wired.arguments));
      }
      return;
    }
    final files = await _repo.saveAttachments(chatId, attachments);
    if (state.isRunning) {
      final say = _composeSay(text, files, spoken: spoken);
      if (queue || !_steer(say)) await _sayLater(say);
      return;
    }
    await _prompt(text, files: files, spoken: spoken);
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
      _view = state.copyWith(
        chat: chat.copyWith(unfinished: false, cutOff: false),
      );
      await _append([
        ChatRecord.turnEnd(messageId: last.id, reason: TurnEnd.aborted),
      ]);
    } else if (!chat.messages.any((m) => m.id == say.id)) {
      final taken = say.copyWith(retraction: Retraction.beforeItsTurn);
      _view = state.copyWith(
        chat: chat.copyWith(messages: [...chat.messages, taken]),
      );
      await _append([
        ...recordsOf([say]),
        RetractRecord(messageId: say.id, retraction: Retraction.beforeItsTurn),
      ]);
    }
  }

  /// Say [message], composed elsewhere — what the conversation that started
  /// a sub-agent tells it — and complete with the reply that answers it once
  /// that reply's turn is over. It steers the turn under way where there is
  /// one, read at that turn's next step, and opens one where there is not.
  /// Nothing answers it where the room was stopped first.
  Future<Answer> ask(Message message) async {
    await _ready;
    final chat = state.chat;
    if (chat == null) return const Answer.none();
    final answer = _asks.awaiting(message.id);
    final stamped = _stamped(message);
    if (state.isRunning) {
      if (!_steer(stamped)) await _sayLater(stamped);
    } else {
      await _schedulePrompt(chat, stamped);
    }
    return answer;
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

  final _asks = _Asks();

  /// Hand each say whose answer is no longer being written its answer, the
  /// turn having [end]ed: the reply [replyId], where it answers the say, or —
  /// with [dropped], the round stopped and what it had not reached thrown
  /// away — whatever there is.
  void _answered({String? replyId, bool dropped = false, TurnEnd? end}) {
    final messages = state.chat?.messages ?? const <Message>[];
    for (final id in _asks.waitedOn) {
      final reply = replyTo(messages, id);
      final writing = reply != null && _turns.containsKey(reply.id);
      final answered = reply != null && reply.id == replyId;
      if (answered || (dropped && !writing)) {
        _asks.answer(
          id,
          reply == null ? const Answer.none() : Answer(reply, end),
        );
      }
    }
  }

  /// React to [messageId] with [reaction], or take it back where it is
  /// already there — the picker's one verb.
  ///
  /// Reacting is said like anything else, to whoever wrote the message — Athena
  /// where the user did — and never steers: it
  /// answers something finished, so while the room runs it waits its turn.
  ///
  /// Taking back is a record, not a deletion. A turn the reaction started
  /// carries on — the reply stays, to delete as any other — while one still
  /// queued is taken off the queue and never runs, which the record says.
  Future<void> react(String messageId, Reaction reaction) async {
    await _ready;
    final chat = state.chat;
    final target = chat?.messages.firstWhereOrNull((m) => m.id == messageId);
    if (chat == null || target == null) return;
    final live = liveReactions(
      chat.messages,
      to: messageId,
      emoji: reaction.emoji,
    ).toList();
    if (live.isNotEmpty) return _retract(live);
    final say = reactionTo(
      target,
      reaction,
      id: _uuid.v4(),
      at: DateTime.now(),
    );
    if (state.isRunning) return _sayLater(_stamped(say));
    await _schedulePrompt(chat, say);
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
    final chat = state.chat;
    if (_disposed || chat == null) return;
    _view = state.copyWith(chat: chat.copyWith(cardStates: next));
  }

  /// Says the user's [answer] to the integration request [requestId] as the
  /// app's notification, routed like a reaction to the agent that asked. The
  /// turn that asked has ended, so this starts one; while another runs, it
  /// waits its turn rather than steering. A request is answered once: a
  /// second answer says nothing.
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
    final say = notice.copyWith(
      parts: [
        ...notice.parts,
        MessagePart.integrationAnswer(
          requestId: requestId,
          author: reply.author,
          answer: answer,
        ),
      ],
    );
    if (state.isRunning) return _sayLater(_stamped(say));
    await _schedulePrompt(chat, say);
  }

  Future<void> _retract(List<Message> reactions) async {
    final records = [
      for (final m in reactions)
        RetractRecord(
          messageId: m.id,
          retraction: _schedule.dropPrompt(m.id)
              ? Retraction.beforeItsTurn
              : Retraction.afterItsTurn,
        ),
    ];
    await _append(records);
    for (final r in records) {
      _updateMessage(r.messageId, (m) => m.copyWith(retraction: r.retraction));
    }
  }

  /// What was said while a turn ran and is still unsaid. The messages are on
  /// the log already — written as they were said — and this is what is left
  /// to say. The composed message itself, so the drain dispatches what the
  /// log holds rather than composing a second one.
  final List<Message> _said = [];

  /// A say made while the room runs. The routing record rides it the moment
  /// it lands — the same stamp a fresh send writes where the prompt is not on
  /// the log yet.
  Message _composeSay(
    String text,
    List<MessagePart> files, {
    bool spoken = false,
  }) => _stamped(
    _repo.composeUserPrompt(
      text,
      project: state.chat?.state.project,
      files: files,
      spoken: spoken,
    ),
  );

  /// [say] with the routing record it lands on the log with.
  Message _stamped(Message say) {
    final chat = state.chat;
    return chat == null
        ? say
        : say.copyWith(addressees: _roster(chat).addressees(say));
  }

  /// Schedule a say made while nothing runs, and run what it addresses.
  Future<void> _schedulePrompt(Chat chat, Message say) async {
    _schedule.addPrompt(_roster(chat).mentioned(say), say);
    await _dispatch();
  }

  /// Hand [say] to the running turn it addresses, to be read at that turn's
  /// next step. False where there is none to take it: a command, a say naming
  /// several members, or one whose addressee is not speaking — those queue.
  bool _steer(Message say) {
    final turn = _steeredBy(say);
    if (turn == null || !turn.steers.offer(say)) return false;
    _showSteering();
    return true;
  }

  /// Whether [text], sent now, would steer a running turn rather than wait
  /// for it: the composer asks, to offer the choice only where there is one.
  bool steers(String text) => _steeredBy(_composeSay(text, const [])) != null;

  _RunningTurn? _steeredBy(Message say) {
    final chat = state.chat;
    if (chat == null || isCommand(say.plainText)) return null;
    if (say.addressees.length > 1) return null;
    final to = _roster(chat).answering(say);
    return _turns.values.firstWhereOrNull((t) => t.agent.handle == to);
  }

  /// The strip, read off the inboxes rather than kept beside them.
  void _showSteering() => _view = state.copyWith(
    steering: [for (final t in _turns.values) ...t.steers.pending],
  );

  /// Send a say still waiting for its turn to read it after the turn instead.
  Future<void> queueSteer(String id) async {
    final say = _unsteer(id);
    if (say != null) await _sayLater(say);
  }

  /// Take back a say its turn has not read yet, as the composer held it: its
  /// text and its files, read back from where sending saved them and removed
  /// there, since nothing on the log names them and a resend saves its own.
  /// Null where the turn already has it; a file whose resource has gone is
  /// left out.
  Future<Draft?> withdrawSteer(String id) async {
    final say = _unsteer(id);
    if (say == null) return null;
    final attachments = await Future.wait(
      say.files.map((f) async {
        final bytes = await _repo.readResource(chatId, f.resource);
        await _repo.deleteResource(chatId, f.resource);
        return bytes == null
            ? null
            : Attachment(
                filename: f.filename,
                mimeType: f.mimeType,
                bytes: bytes,
              );
      }),
    );
    return (text: say.plainText, attachments: attachments.nonNulls.toList());
  }

  Message? _unsteer(String id) {
    final say = _turns.values
        .map((t) => t.steers.withdraw(id))
        .nonNulls
        .firstOrNull;
    if (say != null) _showSteering();
    return say;
  }

  /// Completes once the room has decided about [say]: its turn has opened,
  /// or it waits in the schedule for the turn it is behind.
  Future<void> _sayLater(Message say) async {
    await _land([say]);
    if (state.chat != null) await _drainSaid();
  }

  /// Put [says] on the log and on screen, after whatever is there, left to
  /// be said. It goes through the room's one append funnel; state is re-read
  /// after the write, so what changed in flight is not ours to revert.
  Future<void> _land(List<Message> says) async {
    await _append(recordsOf(says));
    final chat = state.chat;
    if (chat == null) return;
    _view = state.copyWith(
      chat: chat.copyWith(
        messages: [...chat.messages, ...says],
        state: chat.state.copyWith(updatedAt: DateTime.now()),
      ),
    );
    _said.addAll(says);
  }

  /// What was said while a turn ran, in the order it was said: schedule each,
  /// and dispatch what the room may run now. The schedule is the queue — what
  /// waits sits in its member's FIFO, and the settle that ends the turn
  /// dispatches it ([_endTurn]), so a say for a member already speaking waits
  /// for that member's turn to finish instead of opening a second one beside
  /// it. Both ends of the queue — a say landing while a turn runs, and the
  /// drain a finishing turn runs — read it through this one method. Relay
  /// order drops the room's part of that rule, keeping the member's: the
  /// dispatch runs whatever it may, its per-lane check leaving a say for
  /// a busy participant queued while one for an idle one runs at once.
  ///
  /// Completes when the dispatch it asked for has run — at once where the
  /// wave holds what it scheduled.
  Future<void> _drainSaid() async {
    final chat = state.chat;
    if (_disposed || chat == null) return;
    while (_said.isNotEmpty) {
      final said = _said.removeAt(0);
      // The routing is the stamp: the record the say landed with is the
      // room's answer to who it addressed, and is not re-read from the
      // library while the room runs.
      _schedule.addPrompt([for (final a in said.addressees) ?nameOf(a)], said);
    }
    if (_turns.isNotEmpty && _ordering.waitsForWave) return;
    await _dispatch();
  }

  /// Say [text] and run the turn it starts. [files] are already under the
  /// chat's `resources/`. [replacing] makes it another thread beside a prompt
  /// already in the conversation — an edit — rather than the next thing said.
  ///
  /// The prompt is composed once and schedules from there: what it addresses
  /// runs through the ordering like anything else in the room, one member
  /// turn per mention. [replacing] is the exception — an edit answers for
  /// itself, under whoever the prompt it stands beside named.
  Future<void> _prompt(
    String text, {
    List<MessagePart> files = const [],
    Message? replacing,
    bool spoken = false,
    MessageSender? sender,
  }) async {
    final chat = state.chat;
    if (chat == null || state.isRunning) return;
    final at = replacing == null
        ? chat.messages.length
        : chat.messages.indexOf(replacing);
    if (at < 0) return;

    final userMsg = _repo.composeUserPrompt(
      text,
      project: chat.state.project,
      files: files,
      spoken: spoken,
      sender: sender,
    );
    if (replacing != null) {
      await _openTurn(chat: chat, prompt: userMsg, replacing: replacing);
      return;
    }
    await _schedulePrompt(chat, userMsg);
  }

  /// The `/compact` callback's own turn: the ask goes on the log like anything
  /// said, and the turn is one status row while the summarizer runs — no
  /// model loop, no tools. What it produces is the [CompactionRecord], not a
  /// reply: the divider in the conversation is its whole trace, so the turn
  /// ends with an empty reply and nothing else is ever written into it.
  ///
  /// Reached from [send]'s wired arm, which has already refused while a turn
  /// runs — the guards here are its to carry.
  Future<void> _promptCompacting(String arguments) async {
    final chat = state.chat;
    if (chat == null) return;
    final userMsg = _repo.composeUserPrompt(
      "/compact${arguments.isEmpty ? "" : " $arguments"}",
      project: chat.state.project,
    );
    await _openTurn(chat: chat, prompt: userMsg);
  }

  /// `/goal`'s callback. Setting a goal and resuming one start the work: the
  /// message goes on the log as typed, the projection words it as the
  /// kickoff, and [_openTurn] writes the goal record after it — so both wait
  /// for a running turn to finish, as `/compact` does. Pausing and clearing
  /// are a goal record alone, after the last message, and land mid-turn too:
  /// the running turn reads the goal at its next stop. A command that changes
  /// nothing — `/goal` alone, a clear with nothing to clear, a pause of one
  /// already paused, a resume of nothing — writes a [GoalChange.answered] row
  /// instead, so the answer reads where every other change is read. A set or
  /// resume refused because a turn is running is not one of those: it is not
  /// answerable yet, only too early, and it still writes `status`. See "Goals"
  /// in `packages/entoli_core/lib/model/AGENTS.md`.
  Future<void> _goalCommand(GoalCommand command) async {
    final chat = state.chat;
    if (chat == null) return;
    final goal = chat.goal;
    switch (command) {
      case GoalShow():
        await _answerGoal(command, goal);
      case GoalPause():
        if (goal == null || !goal.isActive) {
          await _answerGoal(command, goal);
          return;
        }
        await _markGoal(
          GoalChange.paused,
          goal.objective,
          reason: "Paused by you.",
        );
      case GoalClear():
        if (goal == null) {
          await _answerGoal(command, goal);
          return;
        }
        await _markGoal(GoalChange.cleared, goal.objective);
      case GoalResume():
        if (goal == null) {
          await _answerGoal(command, goal);
          return;
        }
        if (state.isRunning) {
          // Said on the running turn's next step, which is the only place it
          // can be read: a resume is a turn, and one turn per participant.
          _view = state.copyWith(
            status: englishWords.transcript.waitBeforeResumingGoal,
          );
          return;
        }
        await _prompt(command.text);
      case GoalSet():
        if (state.isRunning) {
          _view = state.copyWith(
            status: englishWords.transcript.waitBeforeSettingGoal,
          );
          return;
        }
        await _prompt(command.text);
    }
  }

  /// Say what a command that changed nothing found, as the row every change
  /// leaves: `Goal answered: …`, after the message it was said at.
  ///
  /// A record names the message it stands after, and a chat with nothing said
  /// in it has none — so the answer lands as a message of its own first, as
  /// `!` and `/compact` do. Without it a clear on a fresh chat would be the one
  /// command with nothing to show, which is the case that started this. That
  /// message is the answer's own; nothing addresses a model with it.
  Future<void> _answerGoal(GoalCommand command, ChatGoal? goal) async {
    if (state.chat?.messages.isEmpty ?? false) {
      await _land([_composeSay(command.text, const [])]);
    }
    await _markGoal(GoalChange.answered, goalAnswer(goal));
  }

  /// A goal record after [after] — the last message on the thread where the
  /// caller names none — on the log through the one append queue and on the
  /// chat on screen at once, so the turn reading the goal next sees it. The
  /// goal itself is never kept beside the log: it is what these fold to.
  /// Completes when the line has landed; a turn's event does not wait on it.
  Future<void> _markGoal(
    GoalChange change,
    String objective, {
    String? reason,
    String? after,
  }) {
    final chat = state.chat;
    final anchor = after ?? chat?.messages.lastOrNull?.id;
    if (chat == null || anchor == null) return Future.value();
    final record = GoalRecord(
      afterMessageId: anchor,
      change: change,
      objective: objective,
      reason: reason,
    );
    final written = _append([record]);
    _view = state.copyWith(
      chat: chat.copyWith(goals: [...chat.goals, record.mark]),
    );
    return written;
  }

  /// The compact turn's body, driven from [_openTurn] by the wired check on
  /// the prompt. The turn is already open — the entry seated, the prompt and
  /// its empty reply logged — so this runs the summarizer, writes the marker,
  /// and ends the turn the way any event stream would have. Shaped like the
  /// loop's end so `isRunning`, Stop and the settle rules hold over it.
  Future<void> _runCompactTurn(_RunningTurn turn, String arguments) async {
    // The wait says what it is: a summarizer over a long conversation is a
    // read of minutes, and a spinner that cannot be told apart from a hang is
    // the row that says nothing.
    _view = state.copyWith(
      status: englishWords.transcript.compactingTheConversation,
    );
    try {
      final failure = await compact(
        instructions: arguments.trim().isEmpty ? null : arguments.trim(),
      );
      // A turn the user asked for ends as one that failed, where it wrote no
      // marker, and says why on its reply: a `done` with nothing after it is
      // the compact that seemed never to run.
      if (failure != null && !_disposed) {
        final message = "The conversation could not be compacted. $failure";
        turn.errorLine = message;
        turn.recorder.handle(ErrorEvent(message));
      }
    } catch (e, trace) {
      logFailure("compact", "compact turn failed", e);
      turn.errorLine = "$e".split("\n").first;
      turn.recorder.handle(ErrorEvent("$e", trace: trace.toString()));
    } finally {
      // Unconditional, like the stream path's onDone: the finish is
      // idempotent and `_endTurn` guards its own state, and a turn disposed
      // mid-run still writes its `turnEnd` rather than reading as killed.
      await _finishTurn(turn);
    }
  }

  /// The tail every compaction shares: ask the summarizer, then land the
  /// marker through the repository — whose `_rethread` walk is the one copy
  /// of append/reload/rebuild, reached through this room's own
  /// reentrancy-guarded wrapper so a thread move racing the summarizer
  /// resolves rather than interleaves.
  ///
  /// [recheck] is the auto path's answer to the minutes the summarizer
  /// takes: the room is settled when it starts, and may not be when it ends —
  /// a turn starting while it ran is the session the landing would kill
  /// (`resetSession` stops whatever is running) and rewrite underneath. Where
  /// it is true, the landing is skipped whole — no marker, so the next settle
  /// may retry. The manual compact turn is its own running turn and lands
  /// unconditionally.
  ///
  /// Answers why no marker landed, or null where one did — or where
  /// [recheck] stood the landing down for a turn that started meanwhile,
  /// which the next settle retries and is no failure. An automatic one's
  /// reason is [ChatViewState.compactFailure], there being no turn to put it
  /// on; the manual turn puts its own on its reply.
  Future<String?> compact({
    required String? instructions,
    bool recheck = false,
  }) async {
    final chat = state.chat;
    CompactOutcome? result;
    try {
      result = chat == null
          ? null
          : await _repo.compact(
              conversation,
              history: chat.messages,
              compactions: chat.compactions,
              instructions: instructions,
              viewer: _roster(chat).lead,
            );
    } catch (e) {
      logFailure("compact", "compact failed for $chatId", e);
      result = NotCompacted("Compacting failed: ${"$e".split("\n").first}");
    }
    if (_disposed || (recheck && state.isRunning)) return null;
    switch (result) {
      case null:
        // No chat to compact: nothing to say, and nobody asked.
        return null;
      case NotCompacted(:final reason):
        if (recheck) _view = state.copyWith(compactFailure: reason);
        return reason;
      case Compacted(:final marker):
        // The wrapper's own guard is the reentrancy flag, and it sets the chat
        // on the way through — so nothing to hand back here.
        await _rethread((repo) => repo.appendCompaction(conversation, marker));
        _view = state.copyWith(clearCompactFailure: true);
        return null;
    }
  }

  /// Compact where the last reply's context reached the auto-compact share of
  /// the model's window: a sub-agent's room, between its turns. A chat's
  /// controller does the same off the backend's newest usage.
  ///
  /// [used] is the context the last request held, where the caller knows it
  /// better than the last reply's record does.
  Future<void> compactIfFull({int? used}) async {
    final reading =
        used ??
        state.chat?.messages
            .lastWhereOrNull((m) => m.role == MessageRole.assistant)
            ?.context
            ?.total;
    // Read before the guards: the turn that asks for this is settling still.
    if (reading == null || !await _repo.fillsContext(chatId, reading)) return;
    final chat = state.chat;
    if (_disposed || chat == null || state.isRunning) return;
    // Not twice without a turn below the threshold between: a marker
    // covering the last thing said is the record, which a failed attempt
    // leaves unset.
    if (chat.compactions.lastOrNull?.upToMessageId ==
        chat.messages.lastOrNull?.id) {
      return;
    }
    await compact(instructions: null, recheck: true);
  }

  /// Open a turn: put the prompt, where it is not on the log yet, and the
  /// answering participant's empty reply in the conversation and in the log,
  /// then hand the prompt to that participant.
  ///
  /// The prompt may be composed now or already on the log — said while the
  /// room ran, or the reply a handoff answers. The history the model answers
  /// ends before it, or before [replacing] for a prompt that stands in for
  /// one: `sendPrompt` adds the prompt itself. [replacing] is the message the
  /// turn is an alternative to, and null when this is simply the next thing
  /// said. [member] is who the room has decided answers it, where
  /// scheduling decided ahead of the prompt — a dispatched item — rather than
  /// from it; otherwise the roster answers from the prompt.
  /// [generation] is the dispatch wave the turn belongs to, on the entry for
  /// the handoff that reads it.
  Future<void> _openTurn({
    required Chat chat,
    required Message prompt,
    Message? replacing,
    String? member,
    int generation = 0,
  }) async {
    // By id: a mention list's later member brings the prompt as it was before
    // the first one's turn stamped and logged it.
    final loggedAt = chat.messages.indexWhere((m) => m.id == prompt.id);
    final logged = loggedAt >= 0;
    final at = logged
        ? loggedAt
        : replacing == null
        ? chat.messages.length
        : chat.messages.indexWhere((m) => m.id == replacing.id);
    // An edit whose message has gone since: nothing to stand beside.
    if (at < 0) return;
    final roster = _roster(chat);
    final omada = roster.omada;
    final handle = member ?? roster.answering(prompt);
    // Only ahead of a prompt new to the log: one before a logged prompt would
    // rewrite what the model has already read.
    final reminder =
        replacing == null &&
            !logged &&
            prompt.role == MessageRole.user &&
            answeredByModel(prompt.plainText)
        ? TodoReminder.due(
            chat.messages,
            viewer: handle,
          )?.message(id: _uuid.v4(), to: handle)
        : null;
    final history = [...chat.messages.take(at), ?reminder];
    // The routing record rides the say where it is written — a fresh send's
    // or an edit's say, stamped the one time here and the same copy logged
    // and sent; a say already on the log keeps the record the room made
    // where it landed, the way [omadaOn] is kept, since a member the library
    // lost since does not rewrite the room's past.
    final say = logged
        ? chat.messages[loggedAt]
        : prompt.copyWith(
            omadaOn: omada,
            addressees: roster.addressees(prompt),
          );
    // The room's mode at this turn, stamped on the turn's opener: the page
    // derives sections from these stamps, a separator above an opener that
    // flips from the last one. The implicit off a chat starts in is not a
    // section — nothing separates the first exchange from a chat that never
    // heard of Omada — so the first flip is the on-flip; the off-flip is
    // what bounds an on-section.
    final reply = _newReply(author: "${CompletionKind.agent.trigger}$handle");
    final openingWithMode = logged
        ? [reply.copyWith(omadaOn: omada)]
        : [?reminder, say, reply];
    final updated = chat
        .withTurn(openingWithMode, replacing: replacing)
        .copyWith(state: chat.state.copyWith(updatedAt: DateTime.now()));

    final isFirst = chat.messages.isEmpty;
    _view = state.copyWith(
      chat: updated,
      isRunning: true,
      clearRetry: true,
      clearStatus: true,
      // An automatic compaction's failure is about the conversation as it
      // stood; the next turn's settle is the next try.
      clearCompactFailure: true,
    );
    // The prompt and the empty reply go down before the turn starts, so a chat
    // killed before the model says anything still shows what was asked. What
    // comes back carries the TTL anchor the save resolved, and is kept.
    // The entry takes its seat **before** the save: a sibling settling while
    // it is in flight would read the room as settled and hand off from a
    // wave still opening. Who answers is resolved once: the entry's agent —
    // what relay's busy lane reads — and the one the stream goes to are the
    // same fact.
    final agent = _agent(handle);
    final turn = _openTurnEntry(reply.id, agent, answers: say.id);
    turn.generation = generation;
    // A sub-agent's room borrows its chat's state, and never writes it. The
    // opening is queued before the save is awaited, so a stop landing during
    // the save closes the turn after it rather than above it.
    final saving = conversation.isChat ? _repo.saveState(updated.state) : null;
    final opening = turn.recorder.writeAfter(
      saving,
      recordsOf(
        openingWithMode,
        siblingOf: replacing?.id,
        replacing: replacing != null && !chat.worthAThread(replacing),
      ),
    );
    if (saving != null) applyState(await saving);
    await opening;
    // Only the first message names the chat. The list is not refreshed here:
    // the chat was written, and listed, when it was created.
    if (isFirst) _host.firstSaid(prompt.plainText);

    // Disposed mid-turn — a chat moved while one was starting. The move
    // aborted whatever was running, so this turn never starts; there is
    // nothing to abort here and nothing to write beside the move.
    if (_disposed) return;
    // A callback's turn is run here rather than sent to the agent: the
    // compact machinery is the room's to drive, and the turn ends with the
    // marker it writes rather than an event stream. The dispatch switches on
    // the skill, the way send did — adding a wired skill is an enum entry and
    // an arm here. `/goal` is the one whose turn is a model's.
    final wired = prompt.role == MessageRole.user
        ? wiredSkillFromText(prompt.plainText)
        : null;
    switch (wired?.skill) {
      case WiredSkill.compact:
        unawaited(_runCompactTurn(turn, wired!.arguments));
        return;
      // Setting or resuming a goal: its record goes after the prompt, then
      // the turn is the work, the agent's like any other, the projection
      // wording the message as the kickoff.
      case WiredSkill.goal:
        switch (goalCommandOf(wired!.arguments)) {
          case GoalSet(:final objective):
            unawaited(_markGoal(GoalChange.set, objective, after: prompt.id));
          case GoalResume():
            if (state.chat?.goal case final goal?) {
              unawaited(
                _markGoal(GoalChange.resumed, goal.objective, after: prompt.id),
              );
            }
          default:
        }
      case null:
    }
    // Stopped while it was being written down: the stop has ended it.
    if (turn.stopped.isCompleted) return;
    if (await _stoppedAsItBegins(turn)) return;
    _listen(
      turn,
      agent.take(
        say,
        history: history,
        compactions: chat.compactions,
        replaces: replacing != null,
        // A say nobody else was asked is the answerer's to answer.
        mayDecline: !roster.byDefault(prompt),
        steers: turn.steers,
      ),
    );
  }

  /// The turn's reply. Always role `assistant` — the role is the render
  /// class, not the author; [Message.author] is what names them.
  Message _newReply({required String author}) => Message(
    id: _uuid.v4(),
    role: MessageRole.assistant,
    createdAt: DateTime.now(),
    parts: const [],
    author: author,
  );

  /// Carry on the turn the chat was cut off in. What this produces goes on the
  /// end of the reply that is already there, closed by a second [TurnEndRecord]
  /// when it finishes.
  Future<void> resume() async {
    await _ready;
    if (state.isRunning) return;
    final chat = state.chat;
    if (chat == null || !chat.unfinished) return;
    await _startResume();
  }

  /// The body of [resume] without its guards, so the automatic retry rounds
  /// take the same path the user's Continue button does. The chat is checked
  /// where the caller can still read its answer; the reply is re-read here
  /// because a round sees a chat the previous round just wrote to.
  ///
  /// [replyId] names the reply, and is what the retry branch passes: the
  /// round belongs to one turn, and a room still running another — a
  /// sibling's reply streaming below — must not have this round re-open the
  /// sibling's recorder. Null keeps the old rule, the last assistant message
  /// — a say queued while the round ran (or a sibling reply, under
  /// overlapping turns) can sit below this turn's own.
  Future<void> _startResume({String? replyId}) async {
    final chat = state.chat;
    final reply = replyId == null
        ? chat!.messages.lastWhereOrNull(_resumableReply)
        : chat!.messages.firstWhereOrNull(
            (m) => m.id == replyId && _resumableReply(m),
          );
    if (reply == null) return;

    _view = state.copyWith(
      isRunning: true,
      clearRetry: true,
      clearStatus: true,
    );
    // The member who wrote the reply carries it on; a fresh entry takes them
    // as its lane, which is what relay's busy check reads.
    final agent = _agent(nameOf(reply.author)!);
    final at = chat.messages.indexOf(reply);
    // Kept open across the round: a caller awaiting [turnDone] gets one
    // completion, at the true end, not one per attempt.
    final turn =
        _turns[reply.id] ??
        _openTurnEntry(
          reply.id,
          agent,
          answers: at > 0 ? chat.messages[at - 1].id : null,
        );
    turn.interrupted = false;
    turn.finishing = null;
    turn.recorder.open(reply.id, existing: reply.parts);
    if (await _stoppedAsItBegins(turn)) return;

    _listen(
      turn,
      agent.carryOn(
        history: chat.messages,
        compactions: chat.compactions,
        steers: turn.steers,
      ),
    );
  }

  /// What a turn can be carried on from: an assistant's reply. A command's
  /// turn is ruled out by its prompt, in `endsUnfinished` — not by the reply's
  /// own text, which a model may well start with `!` (a markdown image).
  static bool _resumableReply(Message m) => m.role == MessageRole.assistant;

  void _listen(_RunningTurn turn, Stream<AgentEvent> stream) {
    turn.sub = stream.listen(
      (event) => _onEvent(turn, event),
      onDone: () => _finishTurn(turn),
      onError: (Object e, StackTrace trace) => _onError(turn, e, trace),
    );
  }

  /// The user message that produced [messageId] — itself when it is one,
  /// otherwise the closest one above it.
  Message? _promptFor(Chat chat, String messageId) {
    final from = chat.messages.indexWhere((m) => m.id == messageId);
    if (from < 0) return null;
    final at = chat.messages.lastIndexWhere(
      (m) => m.role == MessageRole.user,
      from,
    );
    return at < 0 ? null : chat.messages[at];
  }

  /// The reply [messageId] names — itself when it is one, otherwise the first
  /// one under it. Null where the turn has none, which is a prompt whose only
  /// reply has been deleted.
  Message? _replyFor(Chat chat, String messageId) {
    final from = chat.messages.indexWhere((m) => m.id == messageId);
    if (from < 0) return null;
    final at = chat.messages.indexWhere(
      (m) => m.role == MessageRole.assistant,
      from,
    );
    return at < 0 ? null : chat.messages[at];
  }

  /// Resend a message with new text, as another thread beside it. The file
  /// parts come across as they are: the resources are already under this chat,
  /// and branching leaves the message they belong to where it is.
  Future<void> editAndResend(String messageId, String text) async {
    final chat = state.chat;
    if (chat == null || state.isRunning) return;
    final prompt = _promptFor(chat, messageId);
    // A reaction is not text to edit: rebuilt from text it would be lost.
    if (prompt == null || prompt.reaction != null) return;
    await _prompt(text, files: prompt.files.toList(), replacing: prompt);
  }

  /// Run the turn again, as another thread beside the reply already there.
  ///
  /// The prompt is not written a second time: it is the branch point, so the
  /// counter lands under the reply — which is the message the arrows move
  /// between. Works from either side of the exchange, and carries on the end
  /// where the reply it would have branched from has been deleted.
  Future<void> regenerate(String messageId) async {
    final chat = state.chat;
    if (chat == null || state.isRunning) return;
    final prompt = _promptFor(chat, messageId);
    if (prompt == null) return;
    // Answered again as it would be now: by whoever the prompt routes to —
    // the same agent while it is still in the room, the default route where
    // it was deleted or Omada went off since.
    await _openTurn(
      chat: chat,
      prompt: prompt,
      replacing: _replyFor(chat, messageId),
    );
  }

  /// Read the thread beside the one [messageId] is on. [step] is -1 or 1 — the
  /// arrows under the message.
  Future<void> stepThread(String messageId, int step) async {
    final chat = _rethreadable;
    final to = chat?.threadBeside(messageId, step);
    if (chat == null || to == null) return;
    await _rethread((repo) => repo.selectThread(chat, to));
  }

  /// Delete the thread [messageId] heads, and everything below it.
  Future<void> deleteThread(String messageId) async {
    final chat = _rethreadable;
    if (chat == null) return;
    await _rethread((repo) => repo.deleteThread(chat, messageId));
  }

  /// The conversation a thread change can be worked out from, or null where
  /// there is none to make. An earlier change still in flight is one of those:
  /// it is about to replace the conversation this one would be computed from,
  /// so a held-down arrow would issue a reload per frame against state that no
  /// longer holds.
  Chat? get _rethreadable =>
      state.isRunning || _rethreading ? null : state.chat;
  bool _rethreading = false;

  Future<void> _rethread(
    Future<Chat> Function(ChatRepository repo) change,
  ) async {
    _rethreading = true;
    try {
      final now = await change(_repo);
      if (!_disposed) _view = state.copyWith(chat: now);
    } finally {
      _rethreading = false;
    }
  }

  void _onEvent(_RunningTurn turn, AgentEvent event) {
    if (_reply == null) return;
    if (event case ToolCallEvent(:final call) when waitsOn(call) != null) {
      turn.delegations.add(call.id);
    }
    // A sub-agent's call, cut off by the app's going: left unanswered, so
    // Continue carries the sub-agent on rather than reading it as over.
    if (event case ToolResultEvent(
      :final result,
    ) when turn.interrupted && turn.delegations.contains(result.callId)) {
      return;
    }

    turn.recorder.handle(event);
    switch (event) {
      // What the recorder already turned into parts. Listed rather than
      // defaulted, so a new kind of event has to be decided about here too.
      case ResponseStart():
      case TextDelta():
      case ReasoningDelta():
      case ReasoningEnd():
      case ToolCallEvent():
      case ArtifactEvent():
      case SkillInstallEvent():
      case IntegrationRequestEvent():
      case ImageEvent():
      case InstructionsReadEvent():
        break;
      case SteerEvent():
        // Read: it is the reply's from here, drawn where it landed.
        _showSteering();
      case ToolResultEvent():
      case ShellRunEvent():
        // The pair completing is the live block's end: the result and the
        // run part are what the conversation keeps of the output from here.
        _view = state.copyWith(
          shellOutput: _withoutTurn(state.shellOutput, turn.replyId),
        );
        break;
      case ErrorEvent(:final message, :final retryable):
        // Whether the round can carry the turn on from this, and the first
        // line for the retry row and the failure notification. Both are
        // turn-scoped view state: the error part is what the conversation
        // keeps, and neither field outlives the turn.
        turn.retryable = retryable;
        turn.errorLine = message.split("\n").first;
        break;
      case StepLimitEvent():
      case InfoEvent():
        break;
      case GoalEvent(:final change, :final objective, :final reason):
        unawaited(
          _markGoal(change, objective, reason: reason, after: turn.replyId),
        );
      case ContextEvent(
        :final usage,
        :final provider,
        :final model,
        :final outputTokens,
      ):
        // What the close will write, on screen before it does.
        _updateMessage(
          turn.replyId,
          (m) => m
              .copyWith(context: usage)
              .withUsage(provider, model, outputTokens),
        );
      case ApprovalRequestEvent(:final approval):
        _view = state.copyWith(
          approvals: {
            ...state.approvals,
            turn.replyId: [...state.approvals[turn.replyId] ?? [], approval],
          },
        );
      case QuestionRequestEvent(:final request):
        _view = state.copyWith(
          questions: {
            ...state.questions,
            turn.replyId: [...state.questions[turn.replyId] ?? [], request],
          },
        );
      case RetryEvent(:final attempt, :final message):
        _view = state.copyWith(retry: "Attempt $attempt failed: $message");
      case ShellOutputEvent(:final text):
        // The live view of a command's output, for the block under the label.
        // Cleared where the pair completes, in the cases above.
        _view = state.copyWith(
          shellOutput: {...state.shellOutput, turn.replyId: text},
        );
      case StatusEvent(:final label):
        _view = label == null
            ? state.copyWith(clearStatus: true)
            : state.copyWith(status: label);
      case DoneEvent(:final aborted):
        if (aborted) turn.recorder.outcome ??= TurnEnd.aborted;
        _view = state.copyWith(
          shellOutput: _withoutTurn(state.shellOutput, turn.replyId),
        );
        _finishTurn(turn);
    }
  }

  /// The turn is over when it has been written, not when the last event
  /// arrives. Writing is asynchronous, so returning before the queue drains would report a
  /// finished turn whose last records are still in flight, and closing the app
  /// in that window would lose them. A write that fails still has to clear
  /// [isRunning], or the composer stays disabled with nothing running.
  ///
  /// The terminal record is the point of this: a log whose last message has no
  /// [TurnEndRecord] was being written when the process died, and that absence
  /// is the only thing that can tell a reload the difference.
  Future<void> _finishTurn(_RunningTurn turn) async {
    // Whoever lands first drives the finish; the rest await its future, so a
    // stop during the retry backoff resolves at the true end, not the guard.
    return turn.finishing ??= _driveTurnToEnd(turn);
  }

  Future<void> _driveTurnToEnd(_RunningTurn turn) async {
    turn.sub?.cancel();
    turn.sub = null;
    // A banner the turn left outstanding was answered deny on its way out —
    // the backend completes it as one — and the record says so, rather than
    // leaving a question nobody ever answered in the log. An interrupted turn
    // records nothing: the turn itself is the open question.
    if (!turn.interrupted) {
      for (final approval in state.approvals[turn.replyId] ?? const []) {
        turn.recorder.recordApprovalAnswer(approval.id, "deny");
      }
    }
    // Null is a turn that was interrupted rather than ended — the log has no
    // closing record, and `?? true` below is the same thing its reader makes
    // of one. See "Carrying on an interrupted turn".
    final TurnEnd? reason;
    if (turn.interrupted) {
      await turn.recorder.interrupt();
      // An interruption is the app going away, not a round ending: what was
      // said stays unsaid, the Continue path carrying the turn on — not
      // dispatched here, which would open a fresh turn mid-teardown.
      _said.clear();
      _schedule.clearQueues();
      reason = null;
    } else {
      turn.recorder.flushDeltas();
      final to = turn.recorder.outcome == null
          ? _routeOf(turn)
          : const <String>[];
      reason = await turn.recorder.close(addressees: to);
      // The routing the close wrote, on the reply in memory too, so the next
      // dispatch's history words it the way a reload would.
      if (to.isNotEmpty) {
        _updateMessage(turn.replyId, (m) => m.copyWith(addressees: to));
      }
    }
    // A retryable failure is a blip the turn is carried on from, not an
    // outcome to report: the round waits out its backoff and re-enters the
    // same resume the user's Continue button takes. The wait holds nothing —
    // the user pressing stop ends it at once, which is what [stopped] is
    // for. The turn's completer stays open across rounds, so a
    // caller awaiting [turnDone] — the reminder runner, voice — gets one
    // completion, at the true end. The entry stays in the table across the
    // rounds — a retry re-opens this entry's recorder, not a fresh one whose
    // completer nobody holds — and leaves the table only at the true end.
    if (reason == TurnEnd.error &&
        turn.retryable &&
        turn.round < _host.turnRetries) {
      final rounds = _host.turnRetries;
      final round = turn.round;
      turn.round++;
      if (_disposed) return;
      _view = state.copyWith(
        retry: "Retrying (${turn.round}/$rounds) — ${turn.errorLine}",
        approvals: _withoutTurn(state.approvals, turn.replyId),
        questions: _withoutTurn(state.questions, turn.replyId),
      );
      // The stop is what ends the wait, not something it waits out: this
      // branch is the turn's `finishing`, which the stop awaits.
      await Future.any([
        retryWait(round, turn.stopped.future),
        turn.stopped.future,
      ]);
      if (turn.stopped.isCompleted) {
        // A stop cut the wait short: still an ending, not a stranded entry.
        await _endTurn(turn, turn.interrupted ? null : turn.recorder.outcome);
        return;
      }
      if (_disposed) return;
      // A deleted chat has nothing to carry on.
      if (state.chat == null) return;
      await _startResume(replyId: turn.replyId);
      return;
    }
    await _endTurn(turn, reason);
  }

  /// The turn's true end: out of the table, the state the ending leaves, the
  /// completer completed, the round's bookkeeping put away. The retry branch
  /// returns here when its wait is cut short — a stop while the backoff runs
  /// is still an ending, whoever's finish reaches it first.
  Future<void> _endTurn(_RunningTurn turn, TurnEnd? reason) async {
    if (_disposed) return;
    final done = turn.done;
    // What was said to the turn and never read goes after it, as a say made
    // to wait would: dispatched below, or left on the log where the round was
    // stopped. Landed while the turn still holds the room, so a send racing
    // this queues behind it.
    final unread = turn.steers.close();
    if (unread.isNotEmpty) {
      _showSteering();
      await _land(unread);
      if (_disposed) return;
    }
    _turns.remove(turn.replyId);
    // The settle reads how deep the round ran when this turn finished; the
    // entry is leaving the table, so the fact stays behind.
    _schedule.finished(turn.replyId, turn.generation);
    // Nothing is left to answer once the turn is over: the backend has already
    // answered its own outstanding questions with nothing, so a banner or a
    // panel still on screen would send its reply into the void. Only this
    // turn's — a sibling still running keeps its own.
    // What a reload would now make of the log, so a turn that gave up is
    // offered straight away rather than only once the chat is opened again —
    // and only one a reload would offer: a callback that failed has nothing
    // to carry on.
    final messages = state.chat?.messages ?? const <Message>[];
    final at = messages.indexWhere((m) => m.id == turn.replyId);
    final prompt = at < 1 ? null : messages[at - 1];
    final carriesOnFrom = prompt == null || carriesOn(prompt);
    _view = state.copyWith(
      chat: state.chat?.copyWith(
        unfinished: (reason?.resumable ?? true) && carriesOnFrom,
        cutOff: reason == null && carriesOnFrom,
      ),
      isRunning: _turns.isNotEmpty,
      approvals: _withoutTurn(state.approvals, turn.replyId),
      questions: _withoutTurn(state.questions, turn.replyId),
      clearRetry: _turns.isEmpty,
      clearStatus: _turns.isEmpty,
      shellOutput: _withoutTurn(state.shellOutput, turn.replyId),
      unfinishedNotice: reason == TurnEnd.stepLimit
          ? Phrase((tr) => tr.transcript.stepLimitReached)
          : null,
    );
    done.complete(reason);
    _tellParent(turn, reason);
    await _host.turnEnded(reason, turn.errorLine);
    if (_disposed) return;
    if (reason == TurnEnd.aborted || reason == TurnEnd.error) {
      // An aborted round is a stopped one: the unsaid is dropped, and a
      // sibling's parked reply goes with it rather than handing off from a
      // round the user stopped.
      _said.clear();
      _schedule.clear();
      _answered(replyId: turn.replyId, end: reason);
      _answered(dropped: true, end: reason);
      return;
    }

    // The room has settled: what was said while it spoke is said next, in
    // the order it was said. Said messages schedule their members the same
    // way anything else does, so a mention in one runs through the ordering
    // like a handoff's does. Handoffs read the room only once the schedule
    // holds nothing — the user's own words dispatch ahead of the agents'.
    // Not awaited: the settle below asks for its own pass, which this one's
    // completion would only have it wait for.
    unawaited(_drainSaid());
    // The context this turn left behind is the one thing that grows without
    // being said, and the host decides whether to compact it. Here, where the
    // turn is over and the session is settled — the summarizer cannot run
    // over a session the loop is still rewriting — and after the drain, so a
    // say it just dispatched reads as a running room.
    if (reason == TurnEnd.done) _host.settledDone();
    // Only now, so whoever asks next on hearing it finds the compaction.
    _answered(replyId: turn.replyId, end: reason);
    await _settle(turn, reason);
    // After the settle, whose handoffs are the room's own next turns: a
    // wake waits behind them rather than talking over them.
    _wakeForUnheard();
  }

  /// How a sub-session's turn ended, told to the chat that started it. Only
  /// a turn that chat's agent opened wakes it; the user's own wait for its
  /// next step.
  void _tellParent(_RunningTurn turn, TurnEnd? reason) {
    final chat = state.chat;
    final parent = chat?.state.parent;
    if (chat == null || parent == null || !conversation.isChat) return;
    if (SessionReport.ofTurn(chat, turn.replyId, reason) case final report?) {
      _host.report(ConversationRef.chat(parent), report);
    }
  }

  /// A turn has ended: the room may hand off. Under the wave orderings the
  /// schedule may still hold what the settle will not run now — an item the
  /// cap stops, or a member's second item behind one still running — and
  /// this turn's reply hands off with the wave, parked for the settle that
  /// ends it, rather than waiting on a schedule that will not drain this
  /// settle. Relay order is the one rule without that wait: nothing parks,
  /// so the reply below is this turn's own and the per-lane check at
  /// dispatch is what holds "one turn per member" against it.
  Future<void> _settle(_RunningTurn turn, TurnEnd? reason) async {
    if (_turns.isNotEmpty && _ordering.waitsForWave) {
      // A sibling is still speaking: this reply hands off when the room
      // settles, not now — the wave waits, whatever order the siblings
      // finished in.
      if (reason == TurnEnd.done) _schedule.park(turn.replyId);
      return;
    }
    final chat = state.chat;
    if (chat == null) return;
    // The room is settled (or relay, which never waits): every reply the
    // wave finished hands off in conversation order, the order they were
    // said — this turn's own first, where it finished the wave. Under relay
    // the list is this turn's own, and what a prior wave parked is drained
    // rather than stranded when the user flips the ordering mid-round.
    final ids = _schedule.settle(reason == TurnEnd.done ? turn.replyId : null);
    final replies = [
      for (final id in ids) chat.messages.firstWhereOrNull((m) => m.id == id),
    ].whereType<Message>().toList();
    _handoff(reason, chat, replies);
    // Whatever the schedule may run now, runs: a queued say, a handoff just
    // scheduled, or a participant's next item behind one still queued — what
    // a failure leaves queued drains through here all the same.
    await _dispatch();
  }

  /// What finished replies hand the baton to. A reply that names members —
  /// each turn ended `done`, nothing a failure leaves carrying — has their
  /// turns scheduled, the room's round, until the generation cap says the
  /// agents have had the floor long enough. The routing is the stamp the
  /// close wrote, as a say's is. A reply that ended with `end_turn` named no
  /// one, so it hands to no one: silence is nothing said, not a veto on what
  /// siblings handed off.
  void _handoff(TurnEnd? reason, Chat chat, List<Message> replies) {
    if (reason != TurnEnd.done || _disposed) return;
    for (final reply in replies) {
      // The wave lands one past the turn that named it: the round's depth is
      // the finished turn's own, and the cap reads it at dispatch.
      _schedule.addHandoff(
        [for (final a in reply.addressees) ?nameOf(a)],
        reply,
        generation: _schedule.generationOf(reply.id),
        thread: chat.messages,
      );
    }
  }

  /// The routing [turn]'s reply closes with: the roster's read of the parts it
  /// ends on, sigils on.
  List<String> _routeOf(_RunningTurn turn) {
    final chat = state.chat;
    final reply = chat?.messages.firstWhereOrNull((m) => m.id == turn.replyId);
    if (chat == null || reply == null) return const [];
    return _roster(chat).addressees(reply.copyWith(parts: turn.recorder.parts));
  }

  /// Run what the schedule may run now, through the room's ordering.
  Future<void> _dispatch() => _schedule.dispatch(
    ordering: () => _ordering,
    cap: () => _host.maxGenerations(state.chat?.state.project),
    busy: () => {for (final turn in _turns.values) turn.agent.handle},
    run: _run,
  );

  /// Open the turn one scheduled item runs as. A handoff's prompt is the
  /// reply that names the member, already in the conversation.
  Future<void> _run(String member, ScheduledItem item) async {
    final chat = state.chat;
    if (chat == null) return;
    await _openTurn(
      chat: chat,
      prompt: (item.userPrompt ?? item.reply)!,
      member: member,
      generation: item.generation,
    );
  }

  /// The room's scheduling order, read at each use so a change reaches the
  /// next dispatch.
  OmadaOrdering get _ordering => _host.ordering(state.chat?.state.project);

  void _onError(_RunningTurn turn, Object e, StackTrace trace) {
    turn.retryable = false;
    final message = e.toString();
    turn.errorLine = message.split("\n").first;
    turn.recorder.handle(ErrorEvent(message, trace: trace.toString()));
    _finishTurn(turn);
  }

  /// Set before the abort is awaited, though `DoneEvent.aborted` would say the
  /// same: killing the turn closes the stream, and a backend that closed it
  /// without the event would let `onDone` reach [_finishTurn] first and record
  /// the turn as having finished.
  Future<void> abort() => _stopAll(_aborting);

  static void _aborting(_RunningTurn turn) =>
      turn.recorder.outcome = TurnEnd.aborted;

  static void _interrupting(_RunningTurn turn) => turn.interrupted = true;

  /// Stop the turn answering [sayId] as [interrupt] or [abort] would: now
  /// where it runs, or as it begins where it has not. Another turn running
  /// meanwhile is not its to stop.
  Future<void> stopAnswering(String sayId, {required bool interrupt}) async {
    if (_turns.values.any((turn) => turn.answers == sayId)) {
      return interrupt ? this.interrupt() : abort();
    }
    _asks.holdStop(sayId, interrupt: interrupt);
  }

  /// Whether a stop waits for the turn answering [sayId].
  bool holdsStop(String sayId) => _asks.holdsStop(sayId);

  /// Completes as the next stop is held: a caller waiting on something else
  /// before it asks looks again.
  Future<void> get stopHeld => _asks.stopHeld;

  /// The stop held for [sayId], dropped: its wait is over.
  void dropStop(String sayId) => _asks.takeStop(sayId);

  /// End [turn] before its model is asked, where a stop waits for the say it
  /// answers.
  Future<bool> _stoppedAsItBegins(_RunningTurn turn) async {
    final interrupt = _asks.takeStop(turn.answers);
    if (interrupt == null) return false;
    if (!turn.stopped.isCompleted) turn.stopped.complete();
    interrupt ? _interrupting(turn) : _aborting(turn);
    await _finishTurn(turn);
    return true;
  }

  /// Stop a turn without ending it: the agent is cancelled and the log is left
  /// **open**, so the chat offers to carry it on. See "Carrying on an
  /// interrupted turn" for why this is not [abort].
  ///
  /// Set before the agent is cancelled, the way [abort] sets its outcome:
  /// cancelling closes the stream, so [_finishTurn] can run from the `onDone`
  /// rather than from the line below, and it has to make the same decision
  /// whichever gets there first.
  Future<void> interrupt() =>
      _stopAll(_interrupting, around: _subAgents.interrupting);

  /// The round stops whole: every running turn is marked, then the agent is
  /// cancelled and each turn finished.
  ///
  /// Post: no turn is in flight.
  Future<void> _stopAll(
    void Function(_RunningTurn) mark, {
    Future<void> Function(Future<void> Function() stop)? around,
  }) async {
    final turns = List.of(_turns.values);
    if (turns.isEmpty) return;
    for (final turn in turns) {
      if (!turn.stopped.isCompleted) turn.stopped.complete();
      mark(turn);
    }
    Future<void> stop() => _repo.abort(conversation);
    await (around == null ? stop() : around(stop));
    await Future.wait([for (final turn in turns) _finishTurn(turn)]);
  }

  /// Answer a banner. The banner is part of the turn's record: its "asked"
  /// part is superseded with the answer, so a reload draws what was asked and
  /// what was answered, not a question nobody ever answered. The turn it
  /// belongs to is read before the approval leaves the view state — after,
  /// the lookup would find nothing, and the record would read asked forever.
  Future<void> respondApproval(
    String approvalId,
    ApprovalResponse r, {
    ToolApproval? approval,
  }) async {
    // The sub-agent's room answers its own, and the list it is in follows.
    if (await _subAgents.respondApproval(approvalId, r, approval: approval)) {
      return;
    }
    await _repo.respondApproval(chatId, approvalId, r, approval: approval);
    final replyId = state.approvals.entries
        .where((e) => e.value.any((a) => a.id == approvalId))
        .map((e) => e.key)
        .firstOrNull;
    if (replyId != null) {
      _turns[replyId]?.recorder.recordApprovalAnswer(approvalId, r.name);
    }
    _view = state.copyWith(
      approvals: _dropItem(state.approvals, approvalId, (a) => a.id),
    );
  }

  /// Answer a request the panel was showing. One entry per question it held,
  /// null where nothing was picked.
  Future<void> answerQuestions(String requestId, List<String?> answers) async {
    await _repo.respondQuestions(chatId, requestId, answers);
    _view = state.copyWith(
      questions: _dropItem(state.questions, requestId, (q) => q.id),
    );
  }

  /// The map without the turn's own entry — what a finished turn leaves of the
  /// view state it was holding, a sibling's kept.
  static Map<String, V> _withoutTurn<V>(Map<String, V> map, String replyId) =>
      Map<String, V>.from(map)..remove(replyId);

  /// The map without [id] from any turn's list.
  static Map<String, List<T>> _dropItem<T>(
    Map<String, List<T>> map,
    String id,
    Object? Function(T) keyOf,
  ) => {
    for (final entry in map.entries)
      entry.key: entry.value.where((item) => keyOf(item) != id).toList(),
  };
}

/// One live turn of the room. The recorder is built per entry — its
/// one-reply assumption is per-instance, which is what keeps [TurnRecorder]
/// unchanged under parallel turns — and the fields below it are the retry
/// machinery, scoped to the turn they carry.
class _RunningTurn {
  _RunningTurn({
    required this.replyId,
    required this.agent,
    required this.answers,
    required this.done,
  });

  /// The reply this turn writes, and the table's key.
  final String replyId;

  /// The say the reply answers: what a stop held for that say finds it by.
  final String? answers;

  /// Who this turn speaks for — what the relay ordering's per-lane busy
  /// check reads.
  final Agent agent;

  /// Everything the turn's events become: the reply's parts, and the records
  /// that persist them.
  late final TurnRecorder recorder;

  /// Completes at the turn's true end — across retry rounds, one completion.
  final Completer<TurnEnd?> done;

  /// The turn's stream subscription, cancelled in [ChatRoom._finishTurn].
  StreamSubscription<AgentEvent>? sub;

  /// What the user says to this turn while it runs. Open across retry rounds,
  /// closed at the turn's true end.
  final SteerInbox steers = SteerInbox();

  /// This turn is being stopped rather than ended — see [ChatRoom.interrupt].
  bool interrupted = false;

  /// The ids of its calls to sub-agents.
  final delegations = <String>{};

  /// The finish in flight once [ChatRoom._finishTurn] has begun, which a
  /// second reach awaits.
  Future<void>? finishing;

  /// Completed by abort and interrupt: it ends a retry backoff in progress,
  /// and a backoff that ran out on its own reads it so the round is not
  /// carried on after the user pressed stop.
  final Completer<void> stopped = Completer<void>();

  /// Whether the turn's last failure can be carried on from, and the line for
  /// the retry row and the failure notification.
  bool retryable = false;
  String errorLine = "";

  /// Retry rounds spent on this turn so far.
  int round = 0;

  /// The dispatch wave this turn belongs to: zero for the user's own, one
  /// and up for what agents handed to each other. The handoff that follows
  /// this turn reads it to know how deep the round has run.
  int generation = 0;
}

/// What callers of [ChatRoom.ask] wait on, by the say they asked with: its
/// answer, and a stop held for a turn that has not begun.
final class _Asks {
  final _answers = <String, Completer<Answer>>{};

  /// True interrupts, false aborts.
  final _stops = <String, bool>{};
  var _stopHeld = Completer<void>();

  Future<Answer> awaiting(String sayId) =>
      (_answers[sayId] ??= Completer<Answer>()).future;

  /// The says still waiting on their answer.
  List<String> get waitedOn => [..._answers.keys];

  void answer(String sayId, Answer answer) =>
      _answers.remove(sayId)?.complete(answer);

  void holdStop(String sayId, {required bool interrupt}) {
    _stops[sayId] = interrupt;
    _stopHeld.complete();
    _stopHeld = Completer<void>();
  }

  bool holdsStop(String sayId) => _stops.containsKey(sayId);

  Future<void> get stopHeld => _stopHeld.future;

  /// The stop held for [sayId], let go of; null where none was.
  bool? takeStop(String? sayId) => _stops.remove(sayId);

  /// Nobody is left to answer: every wait ends with nothing.
  void close() {
    for (final answer in _answers.values) {
      answer.complete(const Answer.none());
    }
    _answers.clear();
  }
}
