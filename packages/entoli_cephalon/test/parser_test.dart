import "package:entoli_cephalon/src/command/command.dart";
import "package:entoli_cephalon/src/command/parser.dart";
import "package:entoli_core/model/cephalon/desktop_host.dart" show MouseButton;
import "package:flutter_test/flutter_test.dart";

void main() {
  CephalonCommand one(String line) => CommandParser().parseLine(line)!;

  test("moves are absolute, or relative where signed, at a speed", () {
    final absolute = one("move 120,45") as MoveCommand;
    expect(
      (absolute.to.x, absolute.to.y, absolute.to.relative),
      (120.0, 45.0, false),
    );
    expect(absolute.speed, Speed.balanced);

    final relative = one("move +10,-20 fast") as MoveCommand;
    expect(
      (relative.to.x, relative.to.y, relative.to.relative),
      (10.0, -20.0, true),
    );
    expect(relative.speed, Speed.fast);
    expect(
      (one("move 3, 4 deliberate") as MoveCommand).speed,
      Speed.deliberate,
    );
    expect(one("move 3,4 slowly"), isA<BadCommand>());
    expect(one("move here"), isA<BadCommand>());
  });

  test("clicks take a button and a count in either order", () {
    final plain = one("click") as ClickCommand;
    expect((plain.button, plain.count), (MouseButton.left, 1));
    final right = one("click right 2") as ClickCommand;
    expect((right.button, right.count), (MouseButton.right, 2));
    final double = one("click 2") as ClickCommand;
    expect((double.button, double.count), (MouseButton.left, 2));
    expect(one("click 9"), isA<BadCommand>());
    expect(one("click sideways"), isA<BadCommand>());
  });

  test("drags, scrolls, keys and the rest", () {
    final drag = one("drag middle 5,6") as DragCommand;
    expect((drag.button, drag.to.x, drag.to.y), (MouseButton.middle, 5.0, 6.0));
    expect((one("drag 5,6") as DragCommand).button, MouseButton.left);
    final scroll = one("scroll -3,2") as ScrollCommand;
    expect((scroll.dy, scroll.dx), (-3, 2));
    expect((one("scroll 4") as ScrollCommand).dx, 0);
    expect((one("press cmd+c") as PressCommand).key, "cmd+c");
    expect((one("hold shift") as HoldCommand).key, "shift");
    expect(one("release"), isA<ReleaseCommand>());
    expect(
      (one("sleep 250") as SleepCommand).duration,
      const Duration(milliseconds: 250),
    );
    expect(
      (one("wait 12.5") as WaitCommand).until,
      const Duration(milliseconds: 12500),
    );
    expect((one("say Opening it now") as SayCommand).text, "Opening it now");
    expect(
      (one("finish Sent the mail.") as FinishCommand).summary,
      "Sent the mail.",
    );
  });

  test("text keeps its own spacing to the end of the line", () {
    expect((one("text  two  spaces ") as TextCommand).text, " two  spaces ");
    expect(one("text"), isA<BadCommand>());
  });

  test("real goes in front of what touches the desktop", () {
    final real = one("real click right") as RealCommand;
    expect(real.line, "real click right");
    expect((real.command as ClickCommand).button, MouseButton.right);
    expect(
      ((one("real text  hi") as RealCommand).command as TextCommand).text,
      " hi",
    );
    for (final line in ["real", "real wait 5", "real real click", "real nap"]) {
      expect(one(line), isA<BadCommand>(), reason: line);
    }
  });

  test("a line that is not a command is told back, never thrown", () {
    final bad = one("I will click the button now.") as BadCommand;
    expect(bad.line, "I will click the button now.");
    expect(bad.reason, "not a command");
    expect(one("press"), isA<BadCommand>());
    expect(one("sleep soon"), isA<BadCommand>());
  });

  test("pauses that never end or overflow are refused", () {
    for (final line in [
      "wait NaN",
      "wait Infinity",
      "wait -Infinity",
      "wait 1e300",
      "sleep 60001",
    ]) {
      expect(one(line), isA<BadCommand>(), reason: line);
    }
    expect(one("sleep 60000"), isA<SleepCommand>());
    expect(one("wait 3600"), isA<WaitCommand>());
  });

  test("lines split across chunks come out whole, in order, with rising "
      "ids", () {
    final parser = CommandParser();
    expect(parser.feed("move 1"), isEmpty);
    expect(parser.feed("0,20\ncli"), [
      isA<MoveCommand>().having((c) => c.to.x, "x", 10),
    ]);
    final rest = [...parser.feed("ck\n\n  \ntext hi"), ...parser.close()];
    expect(rest.map((c) => c.runtimeType), [ClickCommand, TextCommand]);
    expect((rest.last as TextCommand).text, "hi");
    expect(rest.map((c) => c.id), [2, 3]);
    expect(parser.close(), isEmpty);
  });

  test("blank lines and code fences are no commands", () {
    final parser = CommandParser();
    final commands = parser.feed("```\nclick\n```\n\n");
    expect(commands.single, isA<ClickCommand>());
    expect(commands.single.id, 1);
  });
}
