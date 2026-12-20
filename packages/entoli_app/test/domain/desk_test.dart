import "dart:async";
import "dart:typed_data";
import "dart:ui" show Offset, Rect;

import "package:entoli_core/agent/desktop/command.dart";
import "package:entoli_core/agent/desktop/desk.dart";
import "package:entoli_core/agent/desktop/desk_safety.dart";
import "package:entoli_core/model/desktop/desktop_host.dart";
import "package:flutter_test/flutter_test.dart";

/// One 1280x800 display at the origin, or two with a thumbnail beside, the
/// picture's pixels the desktop's points for the large view.
class FakeHost implements DesktopHost {
  FakeHost({this.second = false});

  final bool second;
  final done = <String>[];
  final captured = <int>[];
  final _touches = StreamController<UserTouch>.broadcast(sync: true);
  var pointerAt = Offset.zero;

  /// Holds the next glide until completed.
  Completer<void>? holdGlide;

  static const main = Rect.fromLTWH(0, 0, 1280, 800);
  static const other = Rect.fromLTWH(1280, 0, 1280, 800);

  void touch(TouchScope scope, {String? key}) =>
      _touches.add(UserTouch(scope, key: key));

  @override
  bool get available => true;

  @override
  Future<List<DesktopDisplay>> displays() async => [
    const DesktopDisplay(id: 1, frame: main),
    if (second) const DesktopDisplay(id: 2, frame: other),
  ];

  @override
  Future<DesktopPicture> capture({
    required int active,
    required int width,
  }) async {
    captured.add(active);
    final frames = {1: main, 2: other};
    return DesktopPicture(
      jpeg: Uint8List.fromList([active]),
      width: second ? 1544 : 1280,
      height: 800,
      mouseDisplay: 1,
      views: [
        DisplayView(
          display: active,
          pixels: const Rect.fromLTWH(0, 0, 1280, 800),
          frame: frames[active]!,
        ),
        if (second)
          DisplayView(
            display: active == 1 ? 2 : 1,
            pixels: const Rect.fromLTWH(1288, 0, 256, 160),
            frame: frames[active == 1 ? 2 : 1]!,
          ),
      ],
    );
  }

  @override
  Future<Offset> pointer() async => pointerAt;

  @override
  Future<void> glide(Offset to, Duration over) async {
    done.add("glide ${to.dx.round()},${to.dy.round()}");
    pointerAt = to;
    await holdGlide?.future;
  }

  @override
  Future<void> button(DesktopButton button, {required bool down}) async =>
      done.add("${button.name} ${down ? "down" : "up"}");

  @override
  Future<void> scroll(int dy, int dx) async => done.add("scroll $dy,$dx");

  @override
  Future<void> key(String chord, {required bool down}) async =>
      done.add("$chord ${down ? "down" : "up"}");

  @override
  Future<void> type(String text) async => done.add("type $text");

  @override
  Map<String, String> get hotkeys => const {"spotlight": "cmd+space"};

  @override
  Future<void> releaseAll() async => done.add("release");

  @override
  Future<void> showCursor(bool shown) async {}

  @override
  Future<void> pointCursor(double degrees) async => done.add("angle $degrees");

  /// What is drawn now.
  var marks = <DesktopMark>[];

  @override
  Future<void> mark(List<DesktopMark> marks) async => this.marks = marks;

  @override
  Stream<UserTouch> get touches => _touches.stream;

  @override
  Future<void> watch(bool on) async {}

  @override
  Future<void> confirming(bool on) async => done.add("confirming $on");

  @override
  Future<DesktopFocus> focus() async =>
      const DesktopFocus(element: "text field \"Search\" in Finder");

  @override
  Future<String?> elementAt(Offset at) async => "button \"Send\" in Mail";

  @override
  Future<DesktopPermissions> permissions() async =>
      const DesktopPermissions(screen: true, input: true);

  @override
  Future<void> request(DesktopPermission permission) async {}
}

class FakeSafety implements DeskSafety {
  FakeSafety([this.outcome = SafetyOutcome.allowed]);

  final SafetyOutcome outcome;
  final checked = <List<String>>[];

  /// Holds the next check until completed.
  Completer<void>? hold;

  @override
  Future<SafetyCheck> check(List<String> actions) async {
    checked.add(actions);
    await hold?.future;
    return SafetyCheck(outcome, "not asked for");
  }
}

void main() {
  late FakeHost host;
  late FakeSafety safety;
  late Desk desk;
  var clock = Duration.zero;
  var hungUp = false;

  Future<void> open({
    bool second = false,
    bool watches = false,
    SafetyOutcome outcome = SafetyOutcome.allowed,
  }) async {
    host = FakeHost(second: second);
    safety = FakeSafety(outcome);
    clock = Duration.zero;
    hungUp = false;
    desk = Desk(
      host,
      safety: safety,
      onHangUp: () => hungUp = true,
      monotonic: () => clock,
      now: () => DateTime(2026, 12, 21, 14, 3, 22),
    );
    await desk.begin(watches: watches);
  }

  Future<String> run(String commands) =>
      desk.tools.single.run({"commands": commands});

  group("the parser", () {
    final parser = CommandParser();

    test("reads both syntaxes and signed steps", () {
      final [move, compact, step, scroll, sleep] = parser.parse(
        "move 10,20 fast\nmove30,40\nmove +5,-6\nscroll-3,2\nsleep250",
      );
      expect((move as MoveCommand).speed, Speed.fast.pointsPerSecond);
      expect((compact as MoveCommand).x, 30);
      expect(
        (step as MoveCommand).from(const Offset(100, 100)),
        const Offset(105, 94),
      );
      expect((scroll as ScrollCommand).dy, -3);
      expect(scroll.dx, 2);
      expect((sleep as SleepCommand).pause, const Duration(milliseconds: 250));
    });

    test("types text exactly, trailing spaces and all", () {
      final text = parser.parse("text  two  spaces ").single as TextCommand;
      expect(text.text, " two  spaces ");
    });

    test("reads a drawing, its options and a label's text", () {
      final [rect, label, line, bg] = parser.parse(
        "rect 10,20,110,70 red fill #00ff00 width 4 id box\n"
        "label 5,6 white style title emphasized : Click here : now\n"
        "polyline 1,2 3,4 5,6 blue\n"
        "bg on",
      );
      final box = (rect as MarkCommand).mark;
      expect(box.kind, MarkKind.rect);
      expect(box.points, const [Offset(10, 20), Offset(110, 70)]);
      expect(
        (box.color, box.fill, box.width, box.id),
        ("red", "#00ff00", 4.0, "box"),
      );
      final text = (label as MarkCommand).mark;
      expect(
        (text.text, text.size, text.emphasized),
        ("Click here : now", 28.0, true),
      );
      expect((line as MarkCommand).mark.points, hasLength(3));
      expect((bg as MarkCommand).mark.color, "black");
    });

    test("tells a bad line back rather than throwing", () {
      final [bad, unknown] = parser.parse("click sideways\nfly away");
      expect((bad as BadCommand).reason, contains("left, right or middle"));
      expect((unknown as BadCommand).reason, "not a command");
    });
  });

  test("nothing runs before the model has seen a picture", () async {
    await open();
    expect(await run("click left"), contains("skipped (stale_context)"));
    expect(host.done, isEmpty);
  });

  test("nothing runs on a picture older than the user's own input", () async {
    await open();
    await desk.look();
    clock = const Duration(seconds: 1);
    host.touch(TouchScope.pointer);
    expect(await run("click left"), contains("skipped (stale_context)"));
    expect(host.done, isEmpty);
  });

  test("a reply runs in order, and the status confirms it", () async {
    await open();
    await desk.look();
    final result = await run("move 100,200\nclick left\ntext hi\npress enter");
    expect(host.done, [
      "glide 100,200",
      "left down",
      "left up",
      "type hi",
      "enter down",
      "enter up",
    ]);
    expect(result, contains("#2 click left -> done"));
    final caption = (await desk.look())!.caption;
    expect(caption, contains("Confirmed commands:\n#1 0.00 move 100,200"));
    expect(caption, contains("Date: 2026-12-21 (Monday)"));
    expect(caption, contains("The focused UI element is text field"));
  });

  test("the safety check sees what each action is on", () async {
    await open();
    await desk.look();
    await run("move 10,10\nclick left\ntext hello");
    expect(safety.checked.single, [
      "click left: on button \"Send\" in Mail",
      "text hello: into text field \"Search\" in Finder",
    ]);
  });

  test("a blocked reply runs nothing and says why", () async {
    await open(outcome: SafetyOutcome.blocked);
    await desk.look();
    final result = await run("move 10,10\nclick left");
    expect(host.done, isEmpty);
    expect(result, contains("#2 click left -> blocked (not asked for)"));
  });

  test("the user touching the mouse skips the rest and lets go", () async {
    await open();
    await desk.look();
    host.holdGlide = Completer();
    final running = run("hold shift\nmove 100,100\nclick left\ntext no");
    await pumpEventQueue();
    host.touch(TouchScope.pointer);
    host.holdGlide!.complete();
    final result = await running;
    expect(result, contains("#3 click left -> skipped (user_input)"));
    expect(result, contains("#4 text no -> skipped (user_input)"));
    expect(host.done, isNot(contains("left down")));
    expect(host.done, contains("release"));
    final caption = (await desk.look())!.caption;
    expect(caption, contains("The rest of the affected reply was skipped."));
    expect(caption, contains("Held modifiers: none"));
  });

  test("a click on a thumbnail peeks at that display", () async {
    await open(second: true);
    await desk.look();
    final result = await run("move 1300,50\nclick left");
    expect(result, contains("peeked at display 2"));
    expect(host.done, isNot(contains("left down")));
    await desk.look();
    expect(host.captured, [1, 2]);
  });

  test("a confirm clicks on Tab, and Escape cancels it", () async {
    await open();
    await desk.look();
    final going = run("confirm 60000 50,60");
    await pumpEventQueue();
    host.touch(TouchScope.keyboard, key: "tab");
    expect(await going, contains("-> done"));
    expect(host.done, containsAllInOrder(["glide 50,60", "left down"]));

    host.done.clear();
    final cancelled = run("confirm 60000 70,80\nclick left");
    await pumpEventQueue();
    host.touch(TouchScope.keyboard, key: "escape");
    final result = await cancelled;
    expect(result, contains("-> cancelled"));
    expect(host.done, isNot(contains("left down")));
  });

  test("finish leaves the rest of the reply, and hangup ends it", () async {
    await open();
    await desk.look();
    final result = await run("finish opened it\nclick left");
    expect(result, contains("skipped (after finish)"));
    await run("hangup");
    await pumpEventQueue();
    expect(hungUp, isTrue);
  });

  test("drawings land in desktop points, one replacing its id", () async {
    await open(second: true);
    await desk.look();
    await run("rect 10,10,20,20 id a\ncircle 50,50,5\nrect 30,30,40,40 id a");
    expect(host.marks.map((m) => m.points.first), const [
      Offset(50, 50),
      Offset(30, 30),
    ]);
    expect(
      await run("line 1300,10,1310,20"),
      contains("marks go on the large view"),
    );
    await run("clearAnnotations");
    expect(host.marks, isEmpty);
  });

  test(
    "a later reply cancels a confirm the one before is waiting in",
    () async {
      await open();
      await desk.look();
      final waiting = run("confirm 60000 50,60\nclick left");
      await pumpEventQueue();
      expect(await run("confirm.cancel"), contains("-> done"));
      final result = await waiting;
      expect(result, contains("-> cancelled"));
      expect(result, contains("#2 click left -> skipped (the user cancelled)"));
      expect(host.done, isNot(contains("left down")));
    },
  );

  test("the user acting during the safety check cancels the reply", () async {
    await open();
    await desk.look();
    safety.hold = Completer();
    final going = run("click left");
    await pumpEventQueue();
    clock = const Duration(seconds: 1);
    host.touch(TouchScope.keyboard);
    safety.hold!.complete();
    expect(
      await going,
      contains("cancelled (user_input during the safety check)"),
    );
    expect(host.done, isNot(contains("left down")));
  });

  test(
    "watching, the frame has no words and the answer carries them",
    () async {
      await open(watches: true);
      expect((await desk.look())!.caption, isEmpty);
      host.holdGlide = Completer();
      final running = run("move 10,10\nclick left");
      await pumpEventQueue();
      host.touch(TouchScope.pointer);
      host.holdGlide!.complete();
      await desk.look();
      final result = await running;
      expect(result, contains("The rest of the affected reply was skipped."));
      expect(result, contains("The focused UI element is"));
      expect(result, contains("Monotonic time"));
    },
  );
}
