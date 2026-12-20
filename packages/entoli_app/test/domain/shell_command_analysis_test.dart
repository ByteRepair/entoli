import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/shell.dart" show pathInside;
import "package:entoli_core/model/shell_command_analysis.dart";

void main() {
  ShellCommandAnalysis parse(String command) =>
      ShellCommandAnalysis.parse(command);

  test("what does not tokenize is not modeled", () {
    for (final command in [
      r"""echo "never closed""",
      r"echo $(cat /etc/hostname",
      "echo `cat /etc/hostname`",
      "cat > f <<'EOF'\nbody",
      "cat > f <<",
      "cat > f <<EOF\n`id`\nEOF",
    ]) {
      expect(parse(command).modelable, isFalse, reason: command);
    }
    expect(
      ShellCommandAnalysis.parse("dir", isWindows: true).modelable,
      isFalse,
    );
  });

  group("here-documents", () {
    test("a quoted body is text, whatever it holds", () {
      const body =
          "<pre>| Back | Front |</pre>\n<p>Don't</p> `x` \$(rm a) "
          "\$HOME > b; # c";
      for (final command in [
        "cat >> f.html <<'EOF'\n$body\nEOF",
        'cat > f <<"EOF"\n$body\nEOF',
        "cat > f <<\\EOF\n$body\nEOF",
      ]) {
        expect(parse(command).modelableSegments, [command]);
        expect(commandHeads(command), [(text: "cat", whole: true)]);
      }
    });

    test("<<- strips tabs, and two bodies are read in order", () {
      expect(parse("cat <<-EOF\n\tx | y\n\tEOF").modelable, isTrue);
      expect(
        parse("cat <<'A' - <<'B'\n'\nA\n'\nB\necho done").modelableSegments,
        hasLength(2),
      );
    });

    test("a body goes back on the segment whose << it feeds", () {
      expect(parse("cat <<'EOF' | head\nx | y\nEOF").modelableSegments, [
        "cat <<'EOF'\nx | y\nEOF",
        "head",
      ]);
      // The pipe carries on past the body, so what follows is its own
      // segment and a rule on it still sees it.
      expect(parse("cat <<'EOF' |\nx\nEOF\nrm -rf /tmp/a").modelableSegments, [
        "cat <<'EOF'\nx\nEOF",
        "rm -rf /tmp/a",
      ]);
    });
  });

  test("segments are cut where the parse cuts commands", () {
    expect(parse(r"echo $a; ls").modelableSegments, [r"echo $a", "ls"]);
    expect(parse("ls &> f; cmd 2>&1 | head").modelableSegments, [
      "ls &> f",
      "cmd 2>&1",
      "head",
    ]);
    expect(parse("a &&\nb").modelableSegments, ["a", "b"]);
    expect(
      parse("# a comment\necho hi").modelableSegments!.last,
      endsWith("echo hi"),
    );
  });

  test("the commands a segment runs are found wherever they stand", () {
    const cases = {
      "git status": [(text: "git status", whole: true)],
      r"do rm -f $x": [(text: "rm -f", whole: false)],
      r"A=$B make all > $C": [(text: "make all", whole: true)],
      r"echo $(rm a; $T b)": [
        (text: "rm a", whole: true),
        (text: "", whole: false),
        (text: "echo", whole: false),
      ],
      "(cd x; ls)": [(text: "cd x", whole: true), (text: "ls", whole: true)],
    };
    for (final MapEntry(key: segment, value: heads) in cases.entries) {
      expect(commandHeads(segment), heads, reason: segment);
    }
  });

  test("a redirect cut off by a separator does not throw", () {
    for (final command in ["echo a >| out", "echo a > ; b", "echo a > && b"]) {
      expect(parse(command).modelable, isTrue, reason: command);
      expect(plainCommand(command)?.writes, contains(null), reason: command);
    }
  });

  test("pathInside compares by components", () {
    expect(pathInside("/ws/x/y", "/ws"), isTrue);
    expect(pathInside("/wextra", "/ws"), isFalse);
    expect(pathInside("/ws", "/ws"), isTrue);
  });

  test("a newline ends a command", () {
    expect(isFileToolWork("git log |\nhead -5"), isFalse);
  });

  group("isFileToolWork", () {
    test("names a file read or written through the shell", () {
      for (final command in [
        "cat notes.txt",
        "head -n 20 src/main.c",
        "cd repo && sed -n '80,130p' setup.py",
        "sed -i 's/a/b/' x.txt",
        "echo hi > out.txt",
        "cat > f.txt <<'EOF'\nbody\nEOF",
      ]) {
        expect(isFileToolWork(command), isTrue, reason: command);
      }
    });

    test("leaves pipes, programs and discarded output alone", () {
      for (final command in [
        "git log | head -5",
        "ls -la | sed 's/x/y/'",
        "flutter test",
        "echo done 2>/dev/null",
        "grep -rn foo lib",
      ]) {
        expect(isFileToolWork(command), isFalse, reason: command);
      }
    });
  });
}
