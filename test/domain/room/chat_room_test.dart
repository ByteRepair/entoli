import "dart:async";

import "package:fake_async/fake_async.dart";
import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/agent_backend.dart";
import "package:entoli_core/model/chat_log.dart";
import "package:entoli_core/model/models.dart"
    show
        CallEvents,
        CardStates,
        IntegrationAnswer,
        IntegrationRequestPart,
        JobEnd,
        MessageParts,
        MessageRole,
        Retraction,
        jobEndedEvent;
import "package:entoli_core/model/reaction.dart";
import "package:entoli_core/model/shell_job.dart";
import "package:entoli_core/model/system_notification.dart";
import "package:entoli_core/model/project_settings.dart" show OmadaOrdering;
import "package:entoli_core/model/room/chat_room.dart";
import "package:entoli_core/model/room/room_state.dart";
import "package:entoli_core/model/room/roster.dart";

import "../../fakes.dart";
import "../../harness.dart";

/// A host with no Riverpod behind it: the settings are fields, and what the
/// room tells it is kept.
class _Host implements RoomHost {
  final states = <ChatViewState>[];
  final said = <String>[];
  final ended = <TurnEnd?>[];
  var settled = 0;

  @override
  Roster roster(String? project) =>
      Roster(omada: false, library: testLibrary());

  @override
  OmadaOrdering ordering(String? project) => OmadaOrdering.relay;

  @override
  int maxGenerations(String? project) => 10;

  @override
  int get turnRetries => 0;

  @override
  void stateChanged(ChatViewState state) => states.add(state);

  @override
  void firstSaid(String text) => said.add(text);

  @override
  Future<void> turnEnded(TurnEnd? reason, String errorLine) async =>
      ended.add(reason);

  @override
  void settledDone() => settled++;
}

void main() {
  group("the retry backoff", () {
    test("runs its doubling wait out when nothing stops it", () {
      fakeAsync((async) {
        var waited = false;
        retryWait(2, Completer<void>().future).then((_) => waited = true);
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
        retryWait(10, stopped.future).then((_) => waited = true);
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

  Future<(ChatRoom, _Host)> openRoom() async {
    final chat = await app.repo.createChat();
    final host = _Host();
    return (ChatRoom(chat.state.id, app.repo, host), host);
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
    // The log reads back the same.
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
    await Future<void>.delayed(Duration.zero);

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
    await Future<void>.delayed(Duration.zero);

    expect(host.states, hasLength(seen));
    expect(host.ended, isEmpty);
  });

  test("reset forgets the chat", () async {
    final (room, host) = await openRoom();
    await room.send("hello");
    await room.turnDone;
    room.reset();

    expect(room.state.chat, isNull);
    expect(host.states.last.chat, isNull);
  });

  test(
    "a job that ends between turns is written to the log and the chat",
    () async {
      final (room, host) = await openRoom();
      await room.send("hello");
      await room.turnDone;
      const end = JobEnd(jobId: 1, exitCode: 0, tail: "done");
      app.backend.jobsOf(room.chatId).endings.add((
        callId: "c1",
        command: "make",
        end: end,
      ));
      await waitFor(
        () => room.state.chat?.jobEndOf("c1") != null,
        what: "the end on the chat",
      );

      expect(host.states.last.jobOf("c1"), const JobEnded(end));
      // The state changes before the append lands, which is real I/O; the
      // wake the end starts writes its own records after it.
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

    room.dispose();
    await waitFor(
      () async =>
          (await app.store.loadCardStates(room.chatId)).of("c2") != null,
      what: "sm.json",
    );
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

      jobs.endings.add((
        callId: "c1",
        command: job.command,
        end: const JobEnd(jobId: 3, exitCode: 1, tail: "Error: no pubspec"),
      ));
      await waitFor(() => app.backend.prompts.length == 2, what: "the wake");

      final said = app.backend.prompts.last.prompt.plainText;
      expect(isSystemNotification(said), isTrue);
      expect(said, contains("Background job 3 (`flutter run --profile`)"));
      expect(said, contains("exited with code 1"));
      expect(said, contains("Error: no pubspec"));
      expect(jobs.toldOf, [
        3,
      ], reason: "the next tool result does not say it a second time");
      // The woken turn runs to its end before the app goes.
      await waitFor(() => !room.state.isRunning, what: "the woken turn");
    });

    test("but not where it was stopped", () async {
      final room = await afterATurn();
      final jobs = app.backend.jobsOf(room.chatId);
      jobs.jobs.value = [job];

      jobs.endings.add((
        callId: "c1",
        command: "make",
        end: const JobEnd(jobId: 3, tail: ""),
      ));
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

        jobs.endings.add((
          callId: "c1",
          command: "make",
          end: const JobEnd(jobId: 3, exitCode: 0, tail: ""),
        ));
        await waitFor(
          () => room.state.chat?.jobEndOf("c1") != null,
          what: "the end on the chat",
        );

        expect(app.backend.prompts.length, lessThan(2));
        expect(jobs.toldOf, isEmpty);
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
      final ends = [
        for (final id in [2, 3])
          (
            callId: "c$id",
            command: job.command,
            end: JobEnd(jobId: id, exitCode: 1, tail: "Error $id"),
          ),
      ];
      jobs.unheardEnds.add(ends.last);
      ends.forEach(jobs.endings.add);
      await waitFor(
        () => room.state.chat?.jobEndOf("c3") != null,
        what: "the ends on the chat",
      );
      expect(jobs.toldOf, isEmpty, reason: "no wake while the turn runs");

      app.backend.hold = null;
      hold.complete();
      await waitFor(() => app.backend.prompts.length == 2, what: "the wake");

      final said = app.backend.prompts.last.prompt.plainText;
      expect(isSystemNotification(said), isTrue);
      expect(said, contains("Background job 3 (`flutter run --profile`)"));
      expect(said, isNot(contains("Background job 2")));
      expect(jobs.toldOf, [3]);
      await waitFor(() => !room.state.isRunning, what: "the woken turn");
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
    jobs.endings.add((callId: "c1", command: "make", end: end));
    jobs.jobs.value = const [];
    expect(room.state.jobOf("c1"), const JobEnded(end));
    expect(room.state.runningJobs, isEmpty);
    expect(host.states.last.jobOf("c1"), const JobEnded(end));
  });
}
