import "dart:async";

import "package:entoli_cephalon/src/command/parser.dart";
import "package:entoli_cephalon/src/executor.dart";
import "package:entoli_cephalon/src/status.dart";
import "package:entoli_core/model/cephalon/cephalon_driver.dart";
import "package:entoli_core/model/cephalon/desktop_host.dart";
import "package:entoli_core/model/permission.dart" show ApproveMode;
import "package:flutter_test/flutter_test.dart";

import "fakes.dart";

/// A desktop whose first pointer move fails, as a host could.
class _FailingMoveHost extends FakeHost {
  bool _failed = false;

  @override
  Future<ActPath> act(
    DesktopAction action, {
    Set<ActPath> allowed = ActPath.background,
  }) async {
    if (action is PointerMove && !_failed) {
      _failed = true;
      throw StateError("the pointer could not move");
    }
    return super.act(action, allowed: allowed);
  }
}

void main() {
  late FakeHost host;
  late ApproveMode mode;
  late List<CephalonRequest> asked;
  late bool allow;
  late CephalonExecutor executor;
  late CommandParser parser;
  final picture = pictureOf();

  setUp(() {
    host = FakeHost();
    mode = ApproveMode.ask;
    asked = [];
    allow = true;
    parser = CommandParser();
    executor = CephalonExecutor(
      host,
      approve: (request) async {
        asked.add(request);
        return allow;
      },
      approveMode: () => mode,
      pause: (_) async {},
    );
  });

  Future<List<CommandResult>> run(String lines) async {
    final batch = executor.batch(picture);
    return [
      for (final command in [...parser.feed("$lines\n")])
        await batch.run(command),
    ];
  }

  test("a move only moves the ghost, at picture pixels mapped to points, "
      "timed by its speed", () async {
    final [result] = await run("move 400,200 fast");

    expect(result.outcome, Outcome.done);
    expect(host.log, ["ghost show", "ghost 200.0,100.0 over 80"]);
    expect(asked, isEmpty, reason: "a move touches nothing");
    expect(executor.cursorIn(picture), (x: 400, y: 200));
  });

  test("a relative move steps from the ghost", () async {
    await run("move 400,200\nmove +100,-50");
    expect(host.log.last, "ghost 250.0,75.0 over 250");
  });

  test("a click goes at the ghost, which is put there first", () async {
    mode = ApproveMode.never;
    final results = await run("move 100,100\nclick right 2");

    expect(results.last.outcome, Outcome.done);
    expect(results.last.path, ActPath.targeted);
    expect(host.log.sublist(2), [
      "ghost 50.0,50.0 over 0",
      "right click x2 at 50.0,50.0",
    ]);
  });

  test("a click with no cursor placed fails, telling the model why", () async {
    final [result] = await run("click");
    expect(result.outcome, Outcome.failed);
    expect(result.detail, contains("move first"));
  });

  test("asking mode asks before each action, not for moves or "
      "waits", () async {
    await run("move 10,10\nclick\nsleep 5\npress enter\ntext hi\nfinish done");

    expect(asked.map((r) => (r.command, r.realPointer)), [
      ("click", false),
      ("press enter", false),
      ("text hi", false),
    ]);
  });

  test("auto says what an action is on, but for the real pointer", () async {
    mode = ApproveMode.auto;
    host.under = 'button "Send" in Mail';
    await run("move 10,10\nclick\nreal click");
    expect(asked.map((r) => (r.command, r.on)), [
      ("click", 'button "Send" in Mail'),
      ("real click", null),
    ]);
  });

  test("never runs without asking", () async {
    mode = ApproveMode.never;
    await run("move 10,10\nclick\npress a");
    expect(asked, isEmpty);
    expect(host.acts, hasLength(2));
  });

  test("the real pointer is asked for whatever the mode, and used once "
      "allowed", () async {
    mode = ApproveMode.never;
    host.needsRealPointer = true;
    final [_, click] = await run("move 10,10\nclick");

    expect(asked.single.realPointer, isTrue);
    expect(click.outcome, Outcome.done);
    expect(click.path, ActPath.realPointer);
    expect(host.acts, [
      "refused left click x1 at 5.0,5.0",
      "left click x1 "
          "at 5.0,5.0",
    ]);
  });

  test("is asked once where the host can say beforehand that only the real "
      "pointer will do", () async {
    mode = ApproveMode.ask;
    host
      ..needsRealPointer = true
      ..foresees = true;
    final [_, click] = await run("move 10,10\nclick");

    expect(asked.map((r) => r.realPointer), [true]);
    expect(click.path, ActPath.realPointer);
    expect(host.acts, ["left click x1 at 5.0,5.0"]);
  });

  test("real takes the user's pointer at once, asked for whatever the "
      "mode", () async {
    mode = ApproveMode.never;
    final [_, click] = await run("move 10,10\nreal click");

    expect(asked.single.command, "real click");
    expect(asked.single.realPointer, isTrue);
    expect(click.path, ActPath.realPointer);
    expect(host.paths.last, {ActPath.realPointer});
  });

  test("a denied action is not done", () async {
    allow = false;
    final [_, click] = await run("move 10,10\nclick");

    expect(click.outcome, Outcome.denied);
    expect(host.acts, isEmpty);
  });

  test("the real pointer denied leaves the user's pointer alone", () async {
    mode = ApproveMode.never;
    host.needsRealPointer = true;
    allow = false;
    final [_, click] = await run("move 10,10\nclick");

    expect(click.outcome, Outcome.denied);
    expect(host.acts, ["refused left click x1 at 5.0,5.0"]);
  });

  test("a batch decided on displays that changed is skipped as stale, "
      "asking for the displays once", () async {
    host.screens = [
      const DesktopDisplay(
        id: 1,
        bounds: DesktopRect(0, 0, 800, 600),
        scale: 1,
      ),
    ];
    final results = await run("move 10,10\nclick\nsleep 1");

    expect(results.map((r) => r.outcome), [
      Outcome.skipped,
      Outcome.skipped,
      Outcome.done,
    ]);
    expect(results.first.detail, startsWith("stale"));
    expect(host.displaysAsked, 1);
    expect(host.log, isEmpty);
  });

  test("a drag holds at the ghost, moves in steps beside the ghost, and "
      "lets go", () async {
    mode = ApproveMode.never;
    final [_, drag] = await run("move 0,0\ndrag 200,100");

    expect(drag.outcome, Outcome.done);
    final acts = host.acts;
    expect(acts.first, "left down at 0.0,0.0");
    expect(acts.where((a) => a.startsWith("move ")), hasLength(10));
    expect(acts[acts.length - 2], "move 100.0,50.0");
    expect(acts.last, "left up at 100.0,50.0");
    expect(host.log[host.log.length - 3], "ghost 100.0,50.0 over 25");
    expect(executor.held, isEmpty);
  });

  test("a drag in asking mode is asked once", () async {
    await run("move 0,0\ndrag 200,100");
    expect(asked, hasLength(1));
  });

  test("a drag that fails midway lets the button go", () async {
    mode = ApproveMode.never;
    final failing = _FailingMoveHost();
    host = failing;
    executor = CephalonExecutor(
      host,
      approve: (_) async => true,
      approveMode: () => mode,
      pause: (_) async {},
    );

    final results = await run("move 0,0\ndrag 200,100");

    expect(results.last.outcome, Outcome.failed);
    expect(failing.acts.last, startsWith("left up at "));
    expect(executor.held, isEmpty);
  });

  test("held keys are tracked and release lets go of all", () async {
    mode = ApproveMode.never;
    await run("hold shift\nhold cmd");
    expect(executor.held, {"shift", "cmd"});
    expect(host.acts, ["key shift down", "key cmd down"]);

    final [release] = await run("release");
    expect(release.outcome, Outcome.done);
    expect(executor.held, isEmpty);
    expect(host.acts.last, "release all");
  });

  test("nothing after a command that was not done touches the "
      "desktop", () async {
    mode = ApproveMode.never;
    allow = false;
    final results = await run(
      "move 10,10\nreal click\ntext hi\npress enter\nsleep 1\nfinish Done.",
    );

    expect(results.map((r) => r.outcome), [
      Outcome.done,
      Outcome.denied,
      Outcome.skipped,
      Outcome.skipped,
      Outcome.done,
      Outcome.skipped,
    ]);
    expect(host.acts, isEmpty);
    allow = true;
    expect((await run("press enter")).single.outcome, Outcome.done);
  });

  test("a line that is no command stops nothing after it", () async {
    final results = await run("I will press it now.\npress enter");
    expect(results.last.outcome, Outcome.done);
  });

  test("moving with a button held drags, and release lets go "
      "there", () async {
    mode = ApproveMode.never;
    await run("move 0,0\nhold left\nmove 200,100\nrelease");

    final acts = host.acts;
    expect(acts.first, "left down at 0.0,0.0");
    expect(acts.where((a) => a.startsWith("move ")), hasLength(10));
    expect(acts.sublist(acts.length - 3), [
      "move 100.0,50.0",
      "left up at 100.0,50.0",
      "release all",
    ]);
  });

  test("a button held with the real pointer is dragged with it, once "
      "asked", () async {
    mode = ApproveMode.never;
    await run("move 0,0\nreal hold left\nmove 200,100");

    expect(asked.map((r) => (r.command, r.realPointer)), [
      ("real hold left", true),
      ("move 200,100", true),
    ]);
    expect(host.paths.last, contains(ActPath.realPointer));
  });

  test("finishing lets go of what is held", () async {
    await run("hold shift\nfinish Done.");

    expect(executor.held, isEmpty);
    expect(host.acts, ["key shift down", "release all"]);
  });

  test("a click with a key held is never an accessibility press, which "
      "would lose the key", () async {
    await run("move 10,10\nclick\nhold cmd\nclick\nrelease\nclick");

    const held = {ActPath.targeted};
    expect(host.paths, [
      ActPath.background,
      ActPath.background,
      held,
      ActPath.background,
    ]);
  });

  test("stopping cancels a pending approval and the rest of the "
      "batch", () async {
    final approval = Completer<bool>();
    executor = CephalonExecutor(
      host,
      approve: (_) => approval.future,
      approveMode: () => ApproveMode.ask,
      pause: (_) async {},
    );
    final commands = parser.feed("move 10,10\nclick\npress a\n");
    final batch = executor.batch(picture);
    await batch.run(commands[0]);
    final click = batch.run(commands[1]);
    await pumpEventQueue();
    await executor.stopAll();

    expect((await click).outcome, Outcome.skipped);
    expect((await batch.run(commands[2])).outcome, Outcome.skipped);
    expect(host.acts, ["release all"]);
    approval.complete(true);
  });

  test("stopping cuts a sleep short", () async {
    final sleeping = Completer<void>();
    executor = CephalonExecutor(
      host,
      approve: (_) async => true,
      approveMode: () => ApproveMode.never,
      pause: (_) => sleeping.future,
    );
    final sleep = executor
        .batch(picture)
        .run(parser.feed("sleep 50000\n").single);
    await pumpEventQueue();
    await executor.stopAll();
    expect((await sleep).outcome, Outcome.skipped);
  });

  test("a wait more than a minute ahead fails without waiting", () async {
    final [result] = await run("wait 1000");
    expect(result.outcome, Outcome.failed);
    expect(result.detail, contains("at most 60 s"));
  });

  test("a new batch after a stop runs", () async {
    mode = ApproveMode.never;
    await executor.stopAll();
    final [result] = await run("move 10,10");
    expect(result.outcome, Outcome.done);
  });

  test("bad lines fail with their reason, and the status keeps the "
      "recent", () async {
    final [bad] = await run("hello there");
    expect(bad.outcome, Outcome.failed);
    expect(bad.detail, "not a command");

    for (var i = 0; i < 12; i++) {
      await run("sleep 1");
    }
    final block = executor.statusBlock(picture);
    expect(executor.status.recent, hasLength(10));
    expect(block, contains("Held: nothing"));
    expect(block, contains("Cursor: not placed"));
    expect(block, contains("#13 sleep 1 -> done"));
    expect(block, isNot(contains("hello there")));
    expect(block, matches(RegExp(r"Monotonic: \d+\.\d")));
  });
}
