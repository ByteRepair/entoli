import "dart:async";

import "package:fake_async/fake_async.dart";
import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/background_report.dart";
import "package:entoli_core/model/agent_backend.dart";
import "package:entoli_core/model/chat_log.dart";
import "package:entoli_core/model/models.dart"
    show
        CallEvents,
        CardStates,
        CompletionKind,
        GoalChange,
        IntegrationAnswer,
        IntegrationRequestPart,
        JobEnd,
        MessageParts,
        MessageRole,
        PlanChange,
        Retraction,
        ToolCall,
        ToolResult,
        VoiceExchange,
        jobEndedEvent;
import "package:entoli_core/model/reaction.dart";
import "package:entoli_core/model/shell_job.dart";
import "package:entoli_core/model/system_notification.dart";
import "package:entoli_core/model/project_settings.dart" show OmadaOrdering;
import "package:entoli_core/model/prompt_library.dart";
import "package:entoli_core/model/room/roster.dart";
import "package:entoli_core/model/room/chat_room.dart";
import "package:entoli_core/model/room/room_state.dart";
import "package:entoli_core/model/sub_agents.dart";
import "package:entoli_core/store/file_chat_store.dart";
import "package:entoli_core/transcript/message.dart"
    show CompactionInsert, MarkInsert;
import "package:entoli_core/transcript/transcript.dart";

import "../../fakes.dart";
import "../../harness.dart";
import "../../tracked_disk.dart";

/// A host with no Riverpod: settings are fields and what the room tells it is
/// kept.
class _Host implements RoomHost, RoomSettings {
  final states = <ChatViewState>[];
  final said = <String>[];
  final ended = <TurnEnd?>[];
  var settled = 0;

  /// Holds a turn's end open, as a title still being written does.
  Completer<void>? ending;

  /// The room is gone: reading a setting throws, as a disposed controller's
  /// `ref` does.
  var gone = false;

  @override
  RoomSettings get settings => this;

  /// The members of an Omada room, where the test wants one.
  PromptLibrary? team;
  var order = OmadaOrdering.relay;

  /// Run as the room names its chat: mid-pass, its first turn just seated.
  void Function()? onFirstSaid;

  /// Run once, at the next reading of the roster.
  void Function()? onRoster;

  /// Run at each state the room shows.
  void Function(ChatViewState state)? onState;

  @override
  Roster roster(String? project) {
    final reading = onRoster;
    onRoster = null;
    reading?.call();
    return _read(Roster(omada: team != null, library: team ?? testLibrary()));
  }

  @override
  OmadaOrdering ordering(String? project) => _read(order);

  @override
  int maxGenerations(String? project) => _read(10);

  @override
  RetryPolicy get retry => _read(const RetryPolicy.none());

  T _read<T>(T setting) =>
      gone ? throw StateError("read after dispose") : setting;

  @override
  ChatSubAgents get subAgents => const NoSubAgents();

  @override
  void report(ConversationRef to, BackgroundReport report) {}

  @override
  void stateChanged(ChatViewState state) {
    states.add(state);
    onState?.call(state);
  }

  @override
  void firstSaid(String text) {
    said.add(text);
    onFirstSaid?.call();
  }

  @override
  Future<void> turnEnded(TurnEnd? reason, String errorLine) async {
    ended.add(reason);
    await ending?.future;
  }

  @override
  void settledDone() => settled++;
}

void main() {
  group("the retry backoff", () {
    test("runs its doubling wait out when nothing stops it", () {
      fakeAsync((async) {
        var waited = false;
        exponentialBackoff(
          2,
          Completer<void>().future,
        ).then((_) => waited = true);
        async.elapse(const Duration(milliseconds: 3999));
        expect(waited, isFalse);
        async.elapse(const Duration(milliseconds: 1));
        expect(waited, isTrue);
      });
    });

    test("ends the moment the turn is stopped, its timer with it", () {
      fakeAsync((async) {
        final stopped = Completer<void>();
        var waited = false;
        exponentialBackoff(10, stopped.future).then((_) => waited = true);
        async.elapse(const Duration(seconds: 1));

        stopped.complete();
        async.flushMicrotasks();

        expect(waited, isTrue);
        expect(async.pendingTimers, isEmpty);
      });
    });
  });

  late TestApp app;

  setUp(() => app = TestApp.create());
  tearDown(() => app.dispose());

  /// A room over a new chat, or over [chatId] where one is named.
  Future<(ChatRoom, _Host)> openRoom({String? chatId}) async {
    final id = chatId ?? (await app.repo.createChat()).state.id;
    final host = _Host();
    return (ChatRoom(ConversationRef.chat(id), app.repo, host), host);
  }

  test("a send runs a turn and tells the host each step", () async {
    app.backend.scriptedEvents = const [TextDelta("hi"), DoneEvent()];
    final (room, host) = await openRoom();
    await room.send("hello");
    // `turnDone` completes before the room settles; the settle is the host's
    // last word.
    await waitFor(() => host.settled == 1, what: "the settle");

    expect(host.said, ["hello"]);
    expect(host.ended, [TurnEnd.done]);
    expect(host.settled, 1);
    expect(host.states.last, same(room.state));
    expect(room.state.isRunning, isFalse);
    expect(room.replyText, "hi");
  });

  test(
    "a compaction inside a turn lands its marker on the log and the chat",
    () async {
      app.backend.scriptedEvents = const [
        ResponseStart("r1"),
        TextDelta("working"),
        CompactionEvent(summary: "The work so far.", chatTokens: 12),
        ResponseStart("r2"),
        TextDelta("done"),
        DoneEvent(),
      ];
      final (room, host) = await openRoom();
      await room.send("hello");
      await waitFor(() => host.settled == 1, what: "the settle");

      final chat = room.state.chat!;
      final reply = chat.messages.last;
      final marker = chat.compactions.single;
      // The cut is inside the reply: the part it had written is covered, and
      // whatever was said after the compaction stays after it.
      expect(marker.upToMessageId, reply.id);
      expect(marker.summary, "The work so far.");
      expect(marker.chatTokens, 12);
      expect(marker.coveredParts, 1);
      expect(reply.parts, hasLength(2));
      // The divider is the reply's own, between the part the summary covers
      // and the one said after it.
      final rows = Transcript.of(chat.state.id, chat).rows;
      expect(rows.whereType<CompactionRow>(), isEmpty);
      final row = rows.whereType<MessageRow>().last;
      final cut = row.inserts.single as CompactionInsert;
      expect(cut.summary, "The work so far.");
      expect(cut.after, 1);

      // A reload reads the same marker off the log.
      final reopened = await app.repo.openChat(chat.state.id);
      expect(reopened.compactions.single.upToMessageId, reply.id);
      expect(reopened.compactions.single.coveredParts, 1);
    },
  );

  test(
    "a plan accepted mid-reply is recorded where in the reply it started",
    () async {
      app.backend.scriptedEvents = const [
        ResponseStart("r1"),
        TextDelta("Putting it to you."),
        ToolCallEvent(ToolCall(id: "c1", name: "present_plan")),
        PlanEvent(PlanChange.activated, title: "Ship it"),
        ToolResultEvent(ToolResult(callId: "c1", returnCode: 0, output: "Go.")),
        TextDelta("Working on it."),
        DoneEvent(),
      ];
      final (room, host) = await openRoom();
      await room.send("present it");
      await waitFor(() => host.settled == 1, what: "the settle");

      final chat = room.state.chat!;
      final reply = chat.messages.last;
      // The label follows the call Go accepted, before what was said after it.
      final mark = chat.planMarks.single;
      expect(mark.afterMessageId, reply.id);
      expect(mark.afterParts, 2);
      expect(reply.parts, hasLength(4));

      final rows = Transcript.of(chat.state.id, chat).rows;
      expect(rows.whereType<PlanRow>(), isEmpty);
      final insert =
          rows.whereType<MessageRow>().last.inserts.single as MarkInsert;
      expect(insert.after, 2);
      expect((insert.row as PlanRow).mark, mark);

      // A reload reads the same place off the log.
      final reopened = await app.repo.openChat(chat.state.id);
      expect(reopened.planMarks.single.afterParts, 2);
    },
  );

  test("streamed text still buffered counts as said before a mark", () async {
    app.backend.scriptedEvents = const [
      ResponseStart("r1"),
      TextDelta("All done."),
      GoalEvent(GoalChange.met, "Ship it", reason: "It shipped."),
      DoneEvent(),
    ];
    final (room, host) = await openRoom();
    await room.send("did you ship it");
    await waitFor(() => host.settled == 1, what: "the settle");

    final chat = room.state.chat!;
    expect(chat.messages.last.parts, hasLength(1));
    expect(chat.goals.single.afterParts, 1);
  });

  test("a compaction that fails inside a turn says why on the chat", () async {
    app.backend.scriptedEvents = const [
      ResponseStart("r1"),
      TextDelta("working"),
      CompactionEvent.failed("no room"),
      DoneEvent(),
    ];
    final (room, host) = await openRoom();
    await room.send("hello");
    await waitFor(() => host.settled == 1, what: "the settle");

    // Kept after the turn ends, so the chat can offer to try again.
    expect(
      host.states.map((s) => s.compactFailure?.reason.english).nonNulls,
      contains("no room"),
    );
    expect(room.state.compactFailure?.reason.english, "no room");
    expect(room.state.chat!.compactions, isEmpty);
  });

  test(
    "a reply that grew after a mid-turn cut still compacts at the settle",
    () async {
      app.backend.scriptedEvents = const [
        ResponseStart("r1"),
        TextDelta("working"),
        CompactionEvent(summary: "Halfway.", chatTokens: 5),
        ResponseStart("r2"),
        TextDelta(" and more of it"),
        DoneEvent(),
      ];
      app.backend.scriptedSummary = "Everything so far.";
      final (room, host) = await openRoom();
      await room.send("hello");
      await waitFor(() => host.settled == 1, what: "the settle");

      // The marker covers the first of the reply's two parts; what came after
      // the cut is not in its summary, so a turn that ended over the share is
      // compacted again.
      await room.compactIfFull(used: 999999);
      expect(app.backend.compactionCalls, hasLength(1));
    },
  );

  test("a bare /goal on an empty chat is never handed to a model", () async {
    app.backend.scriptedEvents = const [TextDelta("hi"), DoneEvent()];
    final (room, host) = await openRoom();
    await room.send("/goal");
    await room.send("hello");
    await waitFor(() => host.settled == 1, what: "the settle");
    // A turn the settle opened is running by now, and over once awaited.
    await room.turnDone;

    expect(
      [for (final p in app.backend.prompts) p.prompt.plainText],
      ["hello"],
    );
  });

  test("a steer the turn took stays shown until it is in the reply", () async {
    app.backend.hold = Completer<void>();
    // No end scripted: the turn is still open when its inbox is taken.
    app.backend.scriptedEvents = const [TextDelta("thinking")];
    addTearDown(() => app.backend.hold?.complete());
    final (room, _) = await openRoom();
    addTearDown(room.dispose);
    await room.send("hello");
    await waitFor(() => app.backend.prompts.isNotEmpty, what: "the turn");
    await room.send("and another thing");

    // The agent empties the inbox before reporting the say read, and the page
    // is redrawn in between.
    final taken = app.backend.steers!.take();
    room.applyTitle("renamed");

    expect(taken, hasLength(1));
    expect(room.state.steering, hasLength(1));
  });

  group("what is said to the voice", () {
    const exchange = VoiceExchange(heard: "how long", said: "Not long.");

    List<String> textsOf(ChatRoom room) => [
      for (final message in room.state.chat!.messages) message.plainText,
    ];

    /// What is on screen is what a reload reads back.
    Future<void> expectKept(ChatRoom room, List<String> texts) async {
      expect(textsOf(room), texts);
      await TrackedDisk.atRest();
      final chat = await app.store.load(room.chatId);
      expect(chat.messages.map((m) => m.plainText), texts);
      expect(chat.unfinished, room.state.chat!.unfinished);
    }

    /// A room whose one turn stopped at its step limit, "Looking" said.
    Future<ChatRoom> gaveUp() async {
      app.backend.scriptedEvents = const [
        TextDelta("Looking"),
        StepLimitEvent(50),
      ];
      final (room, _) = await openRoom();
      addTearDown(room.dispose);
      await room.send("fix it");
      await room.turnDone;
      expect(room.state.chat!.unfinished, isTrue);
      await room.exchange(exchange);
      return room;
    }

    test("waits for the turn under way, and is kept after it", () async {
      final hold = app.backend.hold = Completer<void>();
      addTearDown(() {
        if (!hold.isCompleted) hold.complete();
      });
      app.backend.scriptedEvents = const [TextDelta("Fixed.")];
      final (room, _) = await openRoom();
      addTearDown(room.dispose);
      await room.send("fix it");
      await room.exchange(exchange);
      // With one side it is kept only for the agent.
      await room.exchange(const VoiceExchange(said: "Still going."));
      expect(textsOf(room), hasLength(2));
      expect(room.holdsExchanges, isTrue);

      hold.complete();
      await waitFor(() => !room.holdsExchanges, what: "the exchange");
      await expectKept(room, ["fix it", "Fixed.", "how long", "Not long."]);
    });

    test("names the chat it opens, once", () async {
      app.backend.scriptedEvents = const [TextDelta("Fixed."), DoneEvent()];
      final (room, host) = await openRoom();
      addTearDown(room.dispose);
      await room.exchange(exchange);
      expect(host.said, ["how long"]);

      await room.exchange(exchange);
      await room.send("fix it");
      await room.turnDone;
      expect(host.said, ["how long"]);
    });

    test("leaves a turn that gave up to be carried on", () async {
      final room = await gaveUp();
      await expectKept(room, ["fix it", "Looking"]);
      expect(room.state.chat!.unfinished, isTrue);

      app.backend.scriptedEvents = const [TextDelta("Fixed."), DoneEvent()];
      await room.resume();
      await waitFor(() => !room.holdsExchanges, what: "the exchange");
      expect(textsOf(room).skip(2), ["how long", "Not long."]);
      expect(room.state.chat!.unfinished, isFalse);
    });

    test("comes before what is said next instead of carrying on", () async {
      final room = await gaveUp();
      app.backend.scriptedEvents = const [TextDelta("Sure."), DoneEvent()];
      await room.send("never mind");
      await room.turnDone;
      await expectKept(room, [
        "fix it",
        "Looking",
        "how long",
        "Not long.",
        "never mind",
        "Sure.",
      ]);
    });
  });

  test("a room stopped while it seats its members seats no more", () async {
    final (room, host) = await openRoom();
    addTearDown(room.dispose);
    host
      ..order = OmadaOrdering.parallel
      ..team = PromptLibrary([
        for (final name in ["explore", "build", "general"])
          PromptDocument.parse(
            CompletionKind.agent,
            name,
            "---\ndescription: $name\n---\n\nDo $name.\n",
          ),
      ]);
    Future<void>? stopped;
    host.onFirstSaid = () => stopped = room.abort();

    await room.send("@explore, @build and @general, look");
    await stopped;

    expect(app.backend.prompts, isEmpty);
    expect(room.state.isRunning, isFalse);
    final replies = room.state.chat!.messages.where(
      (m) => m.role == MessageRole.assistant,
    );
    expect(replies, hasLength(1));
  });

  test("a stop landing as the turn closes still stops the room", () async {
    final hold = app.backend.hold = Completer<void>();
    // No end scripted: the turn closes when the hold lets its stream end.
    app.backend.scriptedEvents = const [TextDelta("hi")];
    addTearDown(() => app.backend.hold?.complete());
    final (room, host) = await openRoom();
    addTearDown(room.dispose);
    await room.send("hello");
    await waitFor(() => app.backend.prompts.isNotEmpty, what: "the turn");
    await room.send("and another thing");
    final done = room.turnDone;
    // The close routes the reply, its end already decided.
    Future<void>? stopped;
    host.onRoster = () => stopped = room.abort();

    app.backend.hold = null;
    hold.complete();
    await done;
    await stopped;

    expect(stopped, isNotNull);
    expect(room.state.isRunning, isFalse);
    expect(
      [for (final p in app.backend.prompts) p.prompt.plainText],
      ["hello"],
    );
    expect(room.state.chat!.messages.last.plainText, "and another thing");
  });

  test("a stop landing as unread says are written stops it too", () async {
    final hold = app.backend.hold = Completer<void>();
    app.backend.scriptedEvents = const [TextDelta("hi")];
    addTearDown(() => app.backend.hold?.complete());
    final (room, host) = await openRoom();
    addTearDown(room.dispose);
    await room.send("hello");
    await waitFor(() => app.backend.prompts.isNotEmpty, what: "the turn");
    await room.send("and another thing");
    final done = room.turnDone;
    // The turn's end takes the unread say off the strip, then writes it.
    Future<void>? stopped;
    host.onState = (state) {
      if (state.steering.isEmpty) stopped ??= room.abort();
    };

    app.backend.hold = null;
    hold.complete();
    await done;
    await stopped;

    expect(stopped, isNotNull);
    expect(room.state.isRunning, isFalse);
    expect(
      [for (final p in app.backend.prompts) p.prompt.plainText],
      ["hello"],
    );
    expect(room.state.chat!.messages.last.plainText, "and another thing");
  });

  group("in a team", () {
    PromptLibrary team() => PromptLibrary([
      for (final name in ["explore", "build", "general"])
        PromptDocument.parse(
          CompletionKind.agent,
          name,
          "---\ndescription: $name\n---\n\nDo $name.\n",
        ),
    ]);

    test("a say being written when the room stops is not answered", () async {
      app.backend.hold = Completer<void>();
      app.backend.scriptedEvents = const [TextDelta("thinking")];
      addTearDown(() => app.backend.hold?.complete());
      final (room, host) = await openRoom();
      addTearDown(room.dispose);
      host.team = team();
      await room.send("@explore, look");
      await waitFor(() => app.backend.prompts.isNotEmpty, what: "the turn");
      // On screen once written, and not yet given to its member.
      Future<void>? stopped;
      host.onState = (state) {
        final last = state.chat?.messages.lastOrNull?.plainText;
        if (last == "@build, you too") stopped ??= room.abort();
      };

      final answer = room.ask(
        app.repo.composeUserPrompt("@build, you too", project: null),
      );
      final reply = (await answer).reply;
      await stopped;

      expect(stopped, isNotNull);
      expect(reply, isNull);
      expect(room.state.isRunning, isFalse);
      expect([for (final p in app.backend.prompts) p.participant], ["explore"]);
    });

    test("a reply that ended before the stop hands off to no one", () async {
      final held = app.backend.hold = Completer<void>();
      addTearDown(() {
        if (!held.isCompleted) held.complete();
      });
      app.backend.scriptedFor = {
        "build": [
          const [TextDelta("thinking")],
        ],
        "explore": [
          const [TextDelta("ask @general"), DoneEvent()],
        ],
      };
      final (room, host) = await openRoom();
      addTearDown(room.dispose);
      host.team = team();
      await room.send("@build, look");
      await waitFor(() => app.backend.prompts.isNotEmpty, what: "build");
      // The second member's turn ends by itself, and its end is held open.
      app.backend.hold = null;
      final ending = host.ending = Completer<void>();
      await room.send("@explore, look");
      await waitFor(() => host.ended.length == 1, what: "explore's end");

      final stopped = room.abort();
      ending.complete();
      await stopped;
      await room.turnDone;

      expect(host.ended, [TurnEnd.done, TurnEnd.aborted]);
      expect(
        [for (final p in app.backend.prompts) p.participant],
        ["build", "explore"],
      );
    });
  });

  group("in a team, a reply already written", () {
    PromptLibrary team() => PromptLibrary([
      for (final name in ["explore", "build", "general"])
        PromptDocument.parse(
          CompletionKind.agent,
          name,
          "---\ndescription: $name\n---\n\nDo $name.\n",
        ),
    ]);

    /// A whole turn later, so a handoff made meanwhile has reached its member.
    Future<void> aTurnLater(ChatRoom room, _Host host) async {
      final ended = host.ended.length;
      await room.send("@build, and you");
      await waitFor(() => host.ended.length > ended, what: "the next turn");
    }

    /// @build held on its first reply and @explore failed beside it.
    Future<(ChatRoom, _Host, Completer<void>)> buildOutlivesAFailure({
      Future<void> Function(ChatRoom room)? before,
      String says = "thinking",
    }) async {
      final held = app.backend.hold = Completer<void>();
      addTearDown(() {
        if (!held.isCompleted) held.complete();
      });
      app.backend.scriptedFor = {
        "build": [
          [TextDelta(says)],
          const [TextDelta("more done"), DoneEvent()],
        ],
        "explore": [
          const [ErrorEvent("nope"), DoneEvent()],
        ],
        "general": [
          const [TextDelta("here"), DoneEvent()],
        ],
      };
      final (room, host) = await openRoom();
      addTearDown(room.dispose);
      host.team = team();
      await room.send("@build, look");
      await waitFor(() => app.backend.prompts.isNotEmpty, what: "build");
      app.backend.hold = null;
      await before?.call(room);
      await room.send("@explore, look");
      await waitFor(() => host.ended.length == 1, what: "the failure");
      return (room, host, held);
    }

    test("a say made after a sibling failed is answered", () async {
      final (room, host, held) = await buildOutlivesAFailure();

      final answer = room.ask(
        app.repo.composeUserPrompt("@build, more", project: null),
      );
      held.complete();

      expect((await answer).said, "more done");
      expect(host.ended, [TurnEnd.error, TurnEnd.done, TurnEnd.done]);
    });

    test("a say a sibling's failure found unread is answered", () async {
      late final Future<String?> said;
      final (room, _, held) = await buildOutlivesAFailure(
        before: (room) async {
          said = room
              .ask(app.repo.composeUserPrompt("@build, more", project: null))
              .then((answer) => answer.said);
          await waitFor(() => room.state.steering.isNotEmpty, what: "it");
        },
      );

      held.complete();

      expect(await said, "more done");
    });

    test("a reply after a sibling's failure hands off", () async {
      final (_, _, held) = await buildOutlivesAFailure(says: "ask @general");

      held.complete();
      await waitFor(
        () => app.backend.prompts.any((p) => p.participant == "general"),
        what: "the handoff",
      );
    });

    test("a say one member answers and another waits on, stopped", () async {
      final held = app.backend.hold = Completer<void>();
      addTearDown(() {
        if (!held.isCompleted) held.complete();
      });
      app.backend.scriptedEvents = const [TextDelta("on it")];
      final (room, host) = await openRoom();
      addTearDown(room.dispose);
      host.team = team();
      host.order = OmadaOrdering.sequential;
      final answer = room.ask(
        app.repo.composeUserPrompt("@build @explore, look", project: null),
      );
      await waitFor(() => app.backend.prompts.isNotEmpty, what: "the first");

      await room.abort();

      // The turn answering it, not the member it never reached.
      expect((await answer).said, "on it");
      expect(app.backend.prompts, hasLength(1));
    });

    test("a say answered as the room stops keeps its answer", () async {
      app.backend.scriptedEvents = const [TextDelta("done"), DoneEvent()];
      final (room, host) = await openRoom();
      addTearDown(room.dispose);
      host.team = team();
      host.order = OmadaOrdering.sequential;
      final telling = host.ending = Completer<void>();
      final answer = room.ask(
        app.repo.composeUserPrompt("@build @explore, look", project: null),
      );
      await waitFor(() => host.ended.length == 1, what: "the first's end");

      await room.abort();
      telling.complete();

      expect((await answer).said, "done");
      expect(app.backend.prompts, hasLength(1));
    });

    test("a reply after a sibling's failure settles like any other", () async {
      final (room, host, held) = await buildOutlivesAFailure();

      held.complete();
      await waitFor(() => host.settled == 1, what: "the settle");

      expect(room.state.isRunning, isFalse);
    });

    test("hands off to no one where the stop found no turn seated", () async {
      app.backend.scriptedFor = {
        "explore": [
          const [TextDelta("ask @general"), DoneEvent()],
        ],
      };
      final (room, host) = await openRoom();
      addTearDown(room.dispose);
      host.team = team();
      final ending = host.ending = Completer<void>();
      await room.send("@explore, look");
      await waitFor(() => host.ended.length == 1, what: "explore's end");
      expect(room.state.isRunning, isFalse);

      await room.abort();
      host.ending = null;
      ending.complete();
      await aTurnLater(room, host);

      expect(
        [for (final p in app.backend.prompts) p.participant],
        ["explore", "build"],
      );
    });
  });

  group("whoever asked", () {
    test("with a say behind another hears its own reply", () async {
      final held = app.backend.hold = Completer<void>();
      addTearDown(() {
        if (!held.isCompleted) held.complete();
      });
      app.backend.scriptedRounds = [
        const [TextDelta("thinking")],
        const [TextDelta("one"), DoneEvent()],
        const [TextDelta("two"), DoneEvent()],
      ];
      final (room, _) = await openRoom();
      addTearDown(room.dispose);
      await room.send("hello");
      await waitFor(() => app.backend.prompts.isNotEmpty, what: "the turn");
      app.backend.hold = null;
      final first = room.ask(app.repo.composeUserPrompt("a", project: null));
      final second = room.ask(app.repo.composeUserPrompt("b", project: null));
      await waitFor(() => room.state.steering.length == 2, what: "both said");

      held.complete();

      expect((await first).said, "one");
      expect((await second).said, "two");
    });

    test("with a say taken back hears so", () async {
      app.backend.hold = Completer<void>();
      app.backend.scriptedEvents = const [TextDelta("thinking")];
      addTearDown(() => app.backend.hold?.complete());
      final (room, _) = await openRoom();
      addTearDown(room.dispose);
      await room.send("hello");
      await waitFor(() => app.backend.prompts.isNotEmpty, what: "the turn");
      final say = app.repo.composeUserPrompt("wait", project: null);
      final answer = room.ask(say);
      await waitFor(() => room.state.steering.isNotEmpty, what: "the steer");

      await room.withdrawSay(say.id);

      expect((await answer).reply, isNull);
    });

    test("with a say its turn was stopped before reading hears so", () async {
      app.backend.hold = Completer<void>();
      app.backend.scriptedEvents = const [TextDelta("thinking")];
      addTearDown(() => app.backend.hold?.complete());
      final (room, _) = await openRoom();
      addTearDown(room.dispose);
      await room.send("hello");
      await waitFor(() => app.backend.prompts.isNotEmpty, what: "the turn");
      final answer = room.ask(app.repo.composeUserPrompt("x", project: null));
      await waitFor(() => room.state.steering.isNotEmpty, what: "the steer");

      await room.abort();

      expect((await answer).reply, isNull);
    });

    test("with a say behind a turn that failed hears so", () async {
      final held = app.backend.hold = Completer<void>();
      addTearDown(() {
        if (!held.isCompleted) held.complete();
      });
      app.backend.scriptedEvents = const [TextDelta("thinking")];
      final (room, host) = await openRoom();
      addTearDown(room.dispose);
      await room.send("hello");
      await waitFor(() => app.backend.prompts.isNotEmpty, what: "the turn");
      // A command waits its turn rather than steering the one running.
      final say = app.repo.composeUserPrompt("/compact", project: null);
      final answer = room.ask(say);
      await waitFor(
        () => room.state.chat!.messages.last.id == say.id,
        what: "the say",
      );

      app.backend.failHeld("nope");
      app.backend.hold = null;
      held.complete();

      expect((await answer).reply, isNull);
      expect(host.ended, [TurnEnd.error]);
      expect(app.backend.compactionCalls, isEmpty);
    });

    test("with a say the room was stopped before reaching hears so", () async {
      app.backend.hold = Completer<void>();
      app.backend.scriptedEvents = const [TextDelta("thinking")];
      addTearDown(() => app.backend.hold?.complete());
      final (room, _) = await openRoom();
      addTearDown(room.dispose);
      await room.send("hello");
      await waitFor(() => app.backend.prompts.isNotEmpty, what: "the turn");
      // A command waits its turn rather than steering the one running.
      final say = app.repo.composeUserPrompt("/compact", project: null);
      final answer = room.ask(say);
      await waitFor(
        () => room.state.chat!.messages.last.id == say.id,
        what: "the say",
      );

      await room.interrupt();

      expect((await answer).reply, isNull);
      expect(app.backend.compactionCalls, isEmpty);
    });
  });

  test("a turn whose state cannot be saved ends, its say kept", () async {
    app.backend.scriptedEvents = const [TextDelta("hi"), DoneEvent()];
    final (room, host) = await openRoom();
    addTearDown(room.dispose);
    await room.send("hello");
    await waitFor(() => host.settled == 1, what: "the settle");
    // A directory where the state is renamed into place refuses the write.
    final dir = app.config.chatDir(room.chatId);
    app.config.fs.file("$dir/state.json").deleteSync();
    app.config.fs.directory("$dir/state.json/held").createSync(recursive: true);

    await room.send("again");
    await waitFor(() => host.ended.length == 2, what: "its end");

    expect(host.ended, [TurnEnd.done, TurnEnd.error]);
    expect(room.state.isRunning, isFalse);
    expect(app.backend.prompts, hasLength(1));
    final log = app.config.fs.file("$dir/conv.jsonl").readAsStringSync();
    expect(log, contains("again"));
  });

  test("Continue finds its say past a sibling's reply", () async {
    final held = Completer<void>();
    addTearDown(() {
      if (!held.isCompleted) held.complete();
    });
    app.backend.scriptedFor = {
      "build": [
        const [TextDelta("built"), DoneEvent()],
      ],
      "explore": [
        const [TextDelta("looking")],
      ],
    };
    final (room, host) = await openRoom();
    addTearDown(room.dispose);
    host.team = PromptLibrary([
      for (final name in ["explore", "build"])
        PromptDocument.parse(
          CompletionKind.agent,
          name,
          "---\ndescription: $name\n---\n\nDo $name.\n",
        ),
    ]);
    host.order = OmadaOrdering.sequential;
    await room.send("@build @explore, look");
    await waitFor(() => host.ended.length == 1, what: "build's end");
    app.backend.hold = held;
    await waitFor(() => app.backend.prompts.length == 2, what: "explore");
    await room.interrupt();
    final say = room.state.chat!.messages.first;

    // Held for the say, so found only by a turn that knows it answers it.
    await room.stopAnswering(say.id, Stop.abort);
    await room.resume();
    await waitFor(() => host.ended.length == 3, what: "the carried turn");

    expect(host.ended.last, TurnEnd.aborted);
  });

  test("a turn opened as another's failure is told runs whole", () async {
    app.backend.scriptedRounds = [
      const [ErrorEvent("nope"), DoneEvent()],
      const [TextDelta("ok")],
    ];
    final (room, host) = await openRoom();
    addTearDown(room.dispose);
    final telling = host.ending = Completer<void>();
    await room.send("hello");
    await waitFor(() => host.ended.length == 1, what: "the failure");
    host.ending = null;
    final held = app.backend.hold = Completer<void>();
    addTearDown(() {
      if (!held.isCompleted) held.complete();
    });
    await room.send("next");
    await waitFor(() => app.backend.prompts.length == 2, what: "the turn");

    telling.complete();
    app.backend.hold = null;
    held.complete();
    await waitFor(() => host.settled == 1, what: "its settle");

    expect(host.ended, [TurnEnd.error, TurnEnd.done]);
  });

  test("a command stopped while the summarizer reads lands nothing", () async {
    app.backend.scriptedEvents = const [TextDelta("hi"), DoneEvent()];
    app.backend.scriptedSummary = "what was said";
    final reading = app.backend.compactHold = Completer<void>();
    addTearDown(() {
      if (!reading.isCompleted) reading.complete();
    });
    final (room, host) = await openRoom();
    addTearDown(room.dispose);
    await room.send("hello");
    await waitFor(() => host.settled == 1, what: "the settle");
    await room.send("/compact");
    await waitFor(
      () => app.backend.compactionCalls.isNotEmpty,
      what: "the summarizer",
    );

    await room.abort();
    app.backend.compactHold = null;
    reading.complete();
    // A whole turn later, so a marker landed meanwhile has reset the session.
    await room.send("again");
    await waitFor(() => host.settled == 2, what: "the next turn");

    expect(app.backend.resets, isEmpty);
  });

  test("a say made as the room is stopped is answered after", () async {
    final held = app.backend.hold = Completer<void>();
    addTearDown(() {
      if (!held.isCompleted) held.complete();
    });
    app.backend.scriptedEvents = const [TextDelta("thinking")];
    final (room, host) = await openRoom();
    addTearDown(room.dispose);
    await room.send("hello");
    await waitFor(() => app.backend.prompts.isNotEmpty, what: "the turn");
    app.backend.hold = null;
    app.backend.scriptedEvents = const [TextDelta("hi"), DoneEvent()];
    // Stopped after the say was made and before any turn was offered it.
    Future<void>? stopped;
    host.onRoster = () => stopped = room.abort();

    await room.send("next");
    await stopped;
    await waitFor(() => app.backend.prompts.length == 2, what: "the answer");

    expect(
      [for (final p in app.backend.prompts) p.prompt.plainText],
      ["hello", "next"],
    );
    expect(room.state.steering, isEmpty);
  });

  test("a command stopped as its turn opens does not run", () async {
    app.backend.scriptedEvents = const [TextDelta("hi"), DoneEvent()];
    final (room, host) = await openRoom();
    addTearDown(room.dispose);
    await room.send("hello");
    await waitFor(() => host.settled == 1, what: "the settle");
    Future<void>? stopped;
    host.onState = (state) {
      final last = state.chat?.messages.lastOrNull;
      if (state.isRunning && last?.role == MessageRole.assistant) {
        stopped ??= room.abort();
      }
    };

    await room.send("/compact");
    await stopped;
    // A whole turn later, so a summarizer asked for meanwhile has been.
    host.onState = null;
    await room.send("again");
    await waitFor(() => host.settled == 2, what: "the next turn");

    expect(stopped, isNotNull);
    expect(app.backend.compactionCalls, isEmpty);
  });

  test("a stop held for a command's say keeps it from running", () async {
    app.backend.scriptedEvents = const [TextDelta("hi"), DoneEvent()];
    final (room, host) = await openRoom();
    addTearDown(room.dispose);
    await room.send("hello");
    await waitFor(() => host.settled == 1, what: "the settle");
    final say = app.repo.composeUserPrompt("/compact", project: null);

    await room.stopAnswering(say.id, Stop.abort);
    final answer = await room.ask(say);
    await room.send("again");
    await waitFor(() => host.settled == 2, what: "the next turn");

    expect(answer.end, TurnEnd.aborted);
    expect(app.backend.compactionCalls, isEmpty);
  });

  test("the first stop is the one that stands", () async {
    app.backend.hold = Completer<void>();
    app.backend.scriptedEvents = const [TextDelta("thinking")];
    addTearDown(() => app.backend.hold?.complete());
    final (room, host) = await openRoom();
    addTearDown(room.dispose);
    await room.send("hello");
    await waitFor(() => app.backend.prompts.isNotEmpty, what: "the turn");

    await Future.wait([room.abort(), room.interrupt()]);

    expect(host.ended, [TurnEnd.aborted]);
    expect(room.state.chat!.cutOff, isFalse);
  });

  test("a step limit's notice goes with the next turn's end", () async {
    app.backend.scriptedRounds = [
      const [StepLimitEvent(3), DoneEvent()],
      const [ErrorEvent("nope"), DoneEvent()],
    ];
    final (room, host) = await openRoom();
    addTearDown(room.dispose);
    await room.send("hello");
    await waitFor(() => host.ended.length == 1, what: "the step limit");
    expect(room.state.unfinishedNotice, isNotNull);

    await room.send("again");
    await waitFor(() => host.ended.length == 2, what: "the failure");

    expect(host.ended, [TurnEnd.stepLimit, TurnEnd.error]);
    expect(room.state.unfinishedNotice, isNull);
  });

  test("a step limit's notice goes with a change of thread", () async {
    app.backend.scriptedEvents = const [StepLimitEvent(3), DoneEvent()];
    final (room, host) = await openRoom();
    addTearDown(room.dispose);
    await room.send("hello");
    await waitFor(() => host.ended.length == 1, what: "the step limit");
    expect(room.state.unfinishedNotice, isNotNull);

    await room.deleteThread(room.state.chat!.messages.first.id);

    expect(room.state.unfinishedNotice, isNull);
  });

  test("a steer unread at an interruption stays on the log, unsent", () async {
    app.backend.hold = Completer<void>();
    app.backend.scriptedEvents = const [TextDelta("thinking")];
    addTearDown(() => app.backend.hold?.complete());
    final (room, _) = await openRoom();
    addTearDown(room.dispose);
    await room.send("hello");
    await waitFor(() => app.backend.prompts.isNotEmpty, what: "the turn");
    await room.send("and another thing");
    expect(room.state.steering, hasLength(1));

    await room.interrupt();

    expect(room.state.isRunning, isFalse);
    expect(
      [for (final p in app.backend.prompts) p.prompt.plainText],
      ["hello"],
    );
    expect(room.state.chat!.messages.last.plainText, "and another thing");
  });

  test("a reaction to any message is said, and answered", () async {
    app.backend.scriptedEvents = const [TextDelta("hi"), DoneEvent()];
    final (room, host) = await openRoom();
    await room.send("hello");
    await waitFor(() => host.settled == 1, what: "the first settle");

    // The user's own message, which the main agent answers.
    final own = room.state.chat!.messages.first;
    await room.react(own.id, Reaction.thinking);
    await waitFor(() => host.settled == 2, what: "the reaction's settle");

    final messages = room.state.chat!.messages;
    expect(messages, hasLength(4));
    expect(messages[2].role, MessageRole.user);
    expect(messages[2].reaction?.messageId, own.id);
    expect(messages[2].reaction?.emoji, "🤔");
    expect(messages[3].role, MessageRole.assistant);
    final reloaded = await app.repo.openChat(room.chatId);
    expect(reloaded.messages[2].reaction?.excerpt, "hello");
  });

  test("an answer to an integration request is the app's notice, said to "
      "whoever asked", () async {
    app.backend.scriptedEvents = const [
      IntegrationRequestEvent(
        IntegrationRequestPart(
          requestId: "c1",
          integration: "location",
          label: "Location",
          reason: "To look up the weather.",
        ),
      ),
      DoneEvent(),
    ];
    final (room, host) = await openRoom();
    await room.send("what's the weather?");
    await waitFor(() => host.settled == 1, what: "the request's settle");
    final asked = room.state.chat!.messages[1];
    expect(
      asked.parts.whereType<IntegrationRequestPart>().single.reason,
      "To look up the weather.",
    );

    app.backend.scriptedEvents = const [TextDelta("sunny"), DoneEvent()];
    await room.answerIntegration("c1", IntegrationAnswer.allowed);
    await waitFor(() => host.settled == 2, what: "the answer's settle");

    final answer = room.state.chat!.messages[2];
    expect(answer.role, MessageRole.user);
    expect(isSystemNotification(answer.plainText), isTrue);
    expect(answer.plainText, contains("switched on Location"));
    expect(answer.addressees, ["@athena"]);
    expect(room.replyText, "sunny");

    // Answered once: a second answer says nothing.
    await room.answerIntegration("c1", IntegrationAnswer.cancelled);
    expect(room.state.chat!.messages, hasLength(4));
  });

  test("an answer to a request the chat does not hold says nothing", () async {
    final (room, _) = await openRoom();
    await room.answerIntegration("gone", IntegrationAnswer.cancelled);
    expect(room.state.chat!.messages, isEmpty);
  });

  test("taking back a reaction whose turn runs lets that turn finish, and "
      "the log keeps the reaction, retracted", () async {
    app.backend.scriptedEvents = const [TextDelta("hi"), DoneEvent()];
    final (room, host) = await openRoom();
    await room.send("hello");
    await waitFor(() => host.settled == 1, what: "the first settle");

    final hold = app.backend.hold = Completer<void>();
    final own = room.state.chat!.messages.first;
    await room.react(own.id, Reaction.fire);
    await waitFor(() => room.state.isRunning, what: "the reaction's turn");
    // Reacting with what it already has takes it back.
    await room.react(own.id, Reaction.fire);
    expect(room.state.isRunning, isTrue);
    hold.complete();
    await waitFor(() => host.settled == 2, what: "the reaction's settle");

    expect(host.ended.last, TurnEnd.done);
    expect(room.state.chat!.messages, hasLength(4));
    expect(room.state.chat!.messages[2].retraction, Retraction.afterItsTurn);
    final reloaded = await app.repo.openChat(room.chatId);
    expect(reloaded.messages[2].retraction, Retraction.afterItsTurn);
    expect(reactionsOn(reloaded.messages), isEmpty);
  });

  test("a reaction taken back before its turn runs never runs", () async {
    app.backend.scriptedEvents = const [TextDelta("hi"), DoneEvent()];
    final hold = app.backend.hold = Completer<void>();
    final (room, host) = await openRoom();
    await room.send("hello");
    final own = room.state.chat!.messages.first;
    // The room is busy, so the reaction waits its turn.
    await room.react(own.id, Reaction.thumbsUp);
    await room.react(own.id, Reaction.thumbsUp);
    app.backend.hold = null;
    hold.complete();
    await waitFor(() => host.settled == 1, what: "the settle");
    await TrackedDisk.atRest();

    expect(app.backend.prompts, hasLength(1));
    expect(room.state.isRunning, isFalse);
    final reloaded = await app.repo.openChat(room.chatId);
    expect(reloaded.messages.last.retraction, Retraction.beforeItsTurn);
  });

  test("a disposed room tells the host nothing more", () async {
    final hold = app.backend.hold = Completer<void>();
    final (room, host) = await openRoom();
    await room.send("hello");
    room.dispose();
    final seen = host.states.length;
    hold.complete();
    await TrackedDisk.atRest();

    expect(host.states, hasLength(seen));
    expect(host.ended, isEmpty);
  });

  test("a disposed room starts no compaction", () async {
    final (room, host) = await openRoom();
    await room.send("hello");
    await waitFor(() => host.settled == 1, what: "the settle");
    final full = await app.repo.contextWindowOf(room.chatId);

    final compacting = room.compactIfFull(used: full);
    room.dispose();
    await compacting;

    expect(app.backend.compactionCalls, isEmpty);
  });

  test("a room disposed as its turn ends reads no setting after", () async {
    app.backend.scriptedEvents = const [TextDelta("hi"), DoneEvent()];
    final (room, host) = await openRoom();
    final ending = host.ending = Completer<void>();
    await room.send("hello");
    await waitFor(() => host.ended.isNotEmpty, what: "the turn's end");

    room.dispose();
    host.gone = true;
    ending.complete();
    await TrackedDisk.atRest();

    expect(host.settled, 0);
  });

  test("reset forgets the chat", () async {
    final (room, host) = await openRoom();
    await room.send("hello");
    await room.turnDone;
    room.reset();

    expect(room.state.chat, isNull);
    expect(host.states.last.chat, isNull);
  });

  test("reset answers whoever asked with nothing", () async {
    app.backend.hold = Completer<void>();
    addTearDown(() => app.backend.hold?.complete());
    final (room, _) = await openRoom();
    final answer = room.ask(
      app.repo.composeUserPrompt("are you there", project: null),
    );
    await waitFor(() => room.state.isRunning, what: "the asked turn");

    room.reset();

    expect((await answer).reply, isNull);
  });

  test(
    "a job that ends between turns is written to the log and the chat",
    () async {
      final (room, host) = await openRoom();
      await room.send("hello");
      await room.turnDone;
      const end = JobEnd(jobId: 1, exitCode: 0, tail: "done");
      app.backend
          .jobsOf(room.chatId)
          .end(callId: "c1", command: "make", end: end);
      await waitFor(
        () => room.state.chat?.jobEndOf("c1") != null,
        what: "the end on the chat",
      );

      expect(host.states.last.jobOf("c1"), const JobEnded(end));
      // The state changes before the append lands; the wake writes its own
      // records after it.
      final recorded = ChatRecord.callEvent(
        callId: "c1",
        kind: jobEndedEvent,
        data: end.toJson(),
      );
      await waitFor(
        () async =>
            (await app.repo.readRecords(room.chatId)).contains(recorded),
        what: "the end in the log",
      );
      await waitFor(() => !room.state.isRunning, what: "the woken turn");
    },
  );

  test("a card's state is kept off the log, and written to sm.json when "
      "the chat is left", () async {
    final (room, _) = await openRoom();
    await room.send("hello");
    await room.turnDone;

    await room.setCardState("c1", {"page": 1});
    await room.setCardState("c2", {"page": 2});
    await room.setCardState("c1", null);
    expect(room.state.chat!.cardStates.of("c1"), isNull);
    expect(room.state.chat!.cardStates.of("c2"), {"page": 2});
    expect(await app.store.loadCardStates(room.chatId), CardStates.none);

    // What leaving the chat does.
    await app.repo.cards.save(room.chatId);
    expect((await app.store.loadCardStates(room.chatId)).of("c2"), {"page": 2});
    final records = await app.repo.readRecords(room.chatId);
    expect(records.whereType<CallEventRecord>(), isEmpty);
    expect(app.backend.prompts, hasLength(1));
  });

  group("a job that ends between turns wakes the agent", () {
    const job = ShellJob(
      id: 3,
      callId: "c1",
      command: "flutter run --profile",
      logPath: "/l",
    );

    Future<ChatRoom> afterATurn() async {
      final (room, host) = await openRoom();
      await room.send("build it");
      await waitFor(() => host.settled == 1, what: "the settle");
      return room;
    }

    test("with a notification of how it ended", () async {
      final room = await afterATurn();
      final jobs = app.backend.jobsOf(room.chatId);
      jobs.jobs.value = [job];

      jobs.end(
        callId: "c1",
        command: job.command,
        end: const JobEnd(jobId: 3, exitCode: 1, tail: "Error: no pubspec"),
      );
      await waitFor(() => app.backend.prompts.length == 2, what: "the wake");

      final said = app.backend.prompts.last.prompt.plainText;
      expect(isSystemNotification(said), isTrue);
      expect(said, contains("Background job 3 (`flutter run --profile`)"));
      expect(said, contains("exited with code 1"));
      expect(said, contains("Error: no pubspec"));
      expect(
        jobs.inbox.unheard,
        isEmpty,
        reason: "the next tool result does not say it a second time",
      );
      // The woken turn runs to its end before the app goes.
      await waitFor(() => !room.state.isRunning, what: "the woken turn");
    });

    test("but not where it was stopped", () async {
      final room = await afterATurn();
      final jobs = app.backend.jobsOf(room.chatId);
      jobs.jobs.value = [job];

      jobs.end(
        callId: "c1",
        command: "make",
        end: const JobEnd(jobId: 3, tail: ""),
      );
      await waitFor(
        () => room.state.chat?.jobEndOf("c1") != null,
        what: "the end on the chat",
      );

      expect(app.backend.prompts, hasLength(1));
      await waitFor(
        () async =>
            (await app.repo.readRecords(room.chatId)).last is CallEventRecord,
        what: "the end in the log",
      );
    });

    test(
      "nor while a turn is running, which reads it on its next call",
      () async {
        final (room, _) = await openRoom();
        app.backend.hold = Completer<void>();
        await room.send("build it");
        await waitFor(() => room.state.isRunning, what: "the turn under way");
        final jobs = app.backend.jobsOf(room.chatId);
        jobs.jobs.value = [job];

        jobs.end(
          callId: "c1",
          command: "make",
          end: const JobEnd(jobId: 3, exitCode: 0, tail: ""),
        );
        await waitFor(
          () => room.state.chat?.jobEndOf("c1") != null,
          what: "the end on the chat",
        );

        expect(app.backend.prompts.length, lessThan(2));
        expect(jobs.inbox.unheard, hasLength(1), reason: "left to the turn");
        await room.abort();
      },
    );

    test("and one that ended during a turn whose calls never heard of it, "
        "once that turn is over", () async {
      final (room, _) = await openRoom();
      final hold = app.backend.hold = Completer<void>();
      await room.send("build it");
      await waitFor(() => room.state.isRunning, what: "the turn under way");
      final jobs = app.backend.jobsOf(room.chatId);
      // Job 2's end rode a later call of the turn; job 3's came after its
      // last call, while its reply was being written.
      final heard = jobs.end(
        callId: "c2",
        command: job.command,
        end: const JobEnd(jobId: 2, exitCode: 1, tail: "Error 2"),
      );
      jobs.inbox.told(heard);
      final unheard = jobs.end(
        callId: "c3",
        command: job.command,
        end: const JobEnd(jobId: 3, exitCode: 1, tail: "Error 3"),
      );
      await waitFor(
        () => room.state.chat?.jobEndOf("c3") != null,
        what: "the ends on the chat",
      );
      expect(jobs.inbox.unheard, [
        unheard,
      ], reason: "no wake while the turn runs");

      app.backend.hold = null;
      hold.complete();
      await waitFor(() => app.backend.prompts.length == 2, what: "the wake");

      final said = app.backend.prompts.last.prompt.plainText;
      expect(isSystemNotification(said), isTrue);
      expect(said, contains("Background job 3 (`flutter run --profile`)"));
      expect(said, isNot(contains("Background job 2")));
      expect(jobs.inbox.unheard, isEmpty);
      await waitFor(() => !room.state.isRunning, what: "the woken turn");
    });
  });

  group("a sub-agent that reports between turns", () {
    SubAgentReport report({bool stopped = false}) => SubAgentReport(
      agentId: "s1",
      agent: "explore",
      callId: "s1",
      output: "found the parser in lib/parse.dart",
      failed: false,
      stopped: stopped,
    );

    test("wakes the agent with what it found", () async {
      final (room, host) = await openRoom();
      await room.send("look for the parser");
      await waitFor(() => host.settled == 1, what: "the settle");
      final inbox = app.backend.inboxOf(room.conversation);

      inbox.post(report());
      await waitFor(() => app.backend.prompts.length == 2, what: "the wake");

      final said = app.backend.prompts.last.prompt.plainText;
      expect(isSystemNotification(said), isTrue);
      expect(said, contains("found the parser in lib/parse.dart"));
      expect(inbox.unheard, isEmpty);
      await waitFor(() => !room.state.isRunning, what: "the woken turn");
    });

    test("but not where it was stopped", () async {
      final (room, host) = await openRoom();
      await room.send("look for the parser");
      await waitFor(() => host.settled == 1, what: "the settle");
      final inbox = app.backend.inboxOf(room.conversation);

      final stopped = report(stopped: true);
      inbox.post(stopped);

      expect(app.backend.prompts, hasLength(1));
      expect(inbox.unheard, [stopped], reason: "left for the next call");
    });

    test("before the chat was open wakes it once it is", () async {
      final (room, host) = await openRoom();
      await room.send("look for the parser");
      await waitFor(() => host.settled == 1, what: "the settle");
      room.dispose();
      app.backend.inboxOf(room.conversation).post(report());

      final (reopened, _) = await openRoom(chatId: room.chatId);
      await waitFor(() => app.backend.prompts.length == 2, what: "the wake");
      expect(
        app.backend.prompts.last.prompt.plainText,
        contains("found the parser"),
      );
      await waitFor(() => !reopened.state.isRunning, what: "the woken turn");
    });

    test("while the floor is held wakes once it is let go", () async {
      final (room, host) = await openRoom();
      await room.send("look for the parser");
      await waitFor(() => host.settled == 1, what: "the settle");
      final inbox = app.backend.inboxOf(room.conversation);
      final release = Completer<void>();
      final held = room.holdFloor(() => release.future);

      final posted = report();
      inbox.post(posted);
      await pumpEventQueue();
      expect(app.backend.prompts, hasLength(1));
      expect(inbox.unheard, [posted], reason: "not told while held");

      release.complete();
      await held;
      await waitFor(() => app.backend.prompts.length == 2, what: "the wake");
      expect(inbox.unheard, isEmpty);
      await waitFor(() => !room.state.isRunning, what: "the woken turn");
    });

    test("while the floor is held, then stopped, stays unheard", () async {
      final (room, host) = await openRoom();
      await room.send("look for the parser");
      await waitFor(() => host.settled == 1, what: "the settle");
      final inbox = app.backend.inboxOf(room.conversation);
      final release = Completer<void>();
      final held = room.holdFloor(() => release.future);

      final posted = report();
      inbox.post(posted);
      await pumpEventQueue();
      await room.abort();
      release.complete();
      await held;
      await pumpEventQueue();

      expect(app.backend.prompts, hasLength(1));
      expect(inbox.unheard, [posted], reason: "left for the next turn");
      expect(room.owesAWake, isFalse, reason: "the stop waived it");
    });

    test(
      "posted after a stop, while the floor stays held, stays unheard",
      () async {
        final (room, host) = await openRoom();
        await room.send("look for the parser");
        await waitFor(() => host.settled == 1, what: "the settle");
        final inbox = app.backend.inboxOf(room.conversation);
        final release = Completer<void>();
        final held = room.holdFloor(() => release.future);

        await room.abort();
        final posted = report();
        inbox.post(posted);
        await pumpEventQueue();
        release.complete();
        await held;
        await pumpEventQueue();

        expect(app.backend.prompts, hasLength(1));
        expect(inbox.unheard, [posted], reason: "left for the next turn");
        expect(room.owesAWake, isFalse, reason: "the stop waived it");
      },
    );

    test("posted after a stop, while the floor stays held, wakes after a turn "
        "its release seats", () async {
      final (room, host) = await openRoom();
      await room.send("look for the parser");
      await waitFor(() => host.settled == 1, what: "the settle");
      final inbox = app.backend.inboxOf(room.conversation);
      final release = Completer<void>();
      final held = room.holdFloor(() => release.future);

      await room.abort();
      inbox.post(report());
      await room.send("go on");
      await pumpEventQueue();
      release.complete();
      await held;

      // That turn never reads its notes, so the report wakes after it.
      await waitFor(() => app.backend.prompts.length == 3, what: "the wake");
      expect(app.backend.prompts[1].prompt.plainText, "go on");
      expect(app.backend.prompts.last.prompt.plainText, contains("found"));
      await waitFor(() => !room.state.isRunning, what: "the woken turn");
    });

    test(
      "during a turn that is stopped stays unheard, until the next",
      () async {
        final (room, _) = await openRoom();
        final hold = app.backend.hold = Completer<void>();
        app.backend.scriptedEvents = const [];
        unawaited(room.send("look for the parser"));
        await waitFor(() => app.backend.prompts.length == 1, what: "the turn");
        final inbox = app.backend.inboxOf(room.conversation);

        final posted = report();
        inbox.post(posted);
        await pumpEventQueue();
        await room.abort();
        app.backend
          ..hold = null
          ..scriptedEvents = const [DoneEvent()];
        hold.complete();
        await waitFor(() => !room.state.isRunning, what: "the stop");
        await pumpEventQueue();

        expect(app.backend.prompts, hasLength(1));
        expect(inbox.unheard, [posted], reason: "left for the next turn");
        expect(room.owesAWake, isFalse, reason: "the stop waived it");

        // A turn that never reads its notes leaves the report to wake on.
        await room.send("go on");
        await waitFor(() => app.backend.prompts.length == 3, what: "the wake");
        expect(app.backend.prompts.last.prompt.plainText, contains("found"));
        await waitFor(() => !room.state.isRunning, what: "the woken turn");
      },
    );
  });

  test("only a compaction's hold of the floor is published", () async {
    final (room, host) = await openRoom();
    await waitFor(() => room.state.chat != null, what: "the room's load");
    final release = Completer<void>();
    final plain = room.holdFloor(() => release.future);
    await pumpEventQueue();
    expect(host.states.where((s) => s.compacting), isEmpty);

    final compacting = room.holdFloor(() => release.future, compacting: true);
    await pumpEventQueue();
    expect(room.state.compacting, isTrue);

    release.complete();
    await Future.wait([plain, compacting]);
    expect(room.state.compacting, isFalse);
  });

  group("answering again while the floor is held", () {
    test("waits for it to be let go, then runs", () async {
      final (room, host) = await openRoom();
      await room.send("one");
      await waitFor(() => host.settled == 1, what: "the first turn");
      final prompt = room.state.chat!.messages.first;
      final release = Completer<void>();
      final held = room.holdFloor(() => release.future);

      final regenerating = room.regenerate(prompt.id);
      await pumpEventQueue();
      expect(app.backend.prompts, hasLength(1));

      release.complete();
      await held;
      await regenerating;
      await waitFor(() => host.settled == 2, what: "the regenerated turn");
      expect(
        [for (final p in app.backend.prompts) p.prompt.plainText],
        ["one", "one"],
      );
    });

    test("is refused where a say queued meanwhile went first", () async {
      final (room, host) = await openRoom();
      await room.send("one");
      await waitFor(() => host.settled == 1, what: "the first turn");
      final prompt = room.state.chat!.messages.first;
      final release = Completer<void>();
      final held = room.holdFloor(() => release.future);
      await room.send("two");

      final turn = app.backend.hold = Completer<void>();
      final regenerating = room.regenerate(prompt.id);
      release.complete();
      await held;
      await regenerating;
      expect(room.state.isRunning, isTrue);

      app.backend.hold = null;
      turn.complete();
      await waitFor(() => host.settled == 2, what: "the queued say's turn");
      expect(
        [for (final p in app.backend.prompts) p.prompt.plainText],
        ["one", "two"],
      );
      expect(room.state.chat!.branches, isEmpty);
    });

    test("is refused where the room was stopped meanwhile", () async {
      final (room, host) = await openRoom();
      await room.send("one");
      await waitFor(() => host.settled == 1, what: "the first turn");
      final prompt = room.state.chat!.messages.first;
      final release = Completer<void>();
      final held = room.holdFloor(() => release.future);

      final regenerating = room.regenerate(prompt.id);
      await pumpEventQueue();
      await room.abort();
      release.complete();
      await held;
      await regenerating;

      expect(room.state.isRunning, isFalse);
      expect(app.backend.prompts, hasLength(1));
    });

    test("is refused where a say still being written went first", () async {
      app.dispose();
      final config = tempConfig();
      final store = _HeldAppends(config);
      app = TestApp.create(config: config, store: store);
      final (room, host) = await openRoom();
      await room.send("one");
      await waitFor(() => host.settled == 1, what: "the first turn");
      final prompt = room.state.chat!.messages.first;
      final release = Completer<void>();
      final held = room.holdFloor(() => release.future);
      final write = store.holdNext();
      final sending = room.send("two");
      await write.reached;

      final turn = app.backend.hold = Completer<void>();
      final regenerating = room.regenerate(prompt.id);
      release.complete();
      await held;
      write.land.complete();
      await sending;
      await regenerating;
      expect(room.state.isRunning, isTrue);

      app.backend.hold = null;
      turn.complete();
      await waitFor(() => host.settled == 2, what: "the queued say's turn");
      expect(
        [for (final p in app.backend.prompts) p.prompt.plainText],
        ["one", "two"],
      );
      expect(room.state.chat!.branches, isEmpty);
    });

    test("carrying on stops waiting once a stop is held for it", () async {
      app.backend.scriptedEvents = const [
        TextDelta("Looking"),
        StepLimitEvent(50),
      ];
      final (room, _) = await openRoom();
      await room.send("one");
      await room.turnDone;
      expect(room.state.chat!.unfinished, isTrue);
      final say = room.state.chat!.messages.first;
      final release = Completer<void>();
      final held = room.holdFloor(() => release.future);

      var answered = false;
      final answering = room.resumeAnswering(say.id)
        ..whenComplete(() => answered = true);
      await pumpEventQueue();
      expect(answered, isFalse);

      await room.stopAnswering(say.id, Stop.abort);
      expect((await answering).end, TurnEnd.aborted);
      expect(room.state.isRunning, isFalse);
      // Ended as a stop ends a turn: not offered to carry on again.
      expect(room.state.chat!.unfinished, isFalse);
      release.complete();
      await held;
    });
  });

  test("a job goes from running to ended with no step between, the end "
      "landing before the backend drops it", () async {
    final (room, host) = await openRoom();
    await waitFor(() => room.state.chat != null, what: "the room's load");
    final jobs = app.backend.jobsOf(room.chatId);
    const job = ShellJob(id: 1, callId: "c1", command: "serve", logPath: "/l");
    jobs.jobs.value = [job];
    expect(room.state.jobOf("c1"), const JobRunning(job));

    const end = JobEnd(jobId: 1, exitCode: 0, tail: "");
    jobs.end(callId: "c1", command: "make", end: end);
    jobs.jobs.value = const [];
    expect(room.state.jobOf("c1"), const JobEnded(end));
    expect(room.state.runningJobs, isEmpty);
    expect(host.states.last.jobOf("c1"), const JobEnded(end));
    await waitFor(() => host.settled == 1, what: "the woken turn");
  });
}

/// A chat store whose next append waits until the test lets it land.
class _HeldAppends extends FileChatStore {
  _HeldAppends(super.config);

  ({Completer<void> reached, Completer<void> land})? _next;

  ({Future<void> reached, Completer<void> land}) holdNext() {
    final next = _next = (reached: Completer<void>(), land: Completer<void>());
    return (reached: next.reached.future, land: next.land);
  }

  @override
  Future<void> append(String chatId, List<ChatRecord> records) async {
    final next = _next;
    if (next != null) {
      _next = null;
      next.reached.complete();
      await next.land.future;
    }
    return super.append(chatId, records);
  }
}
