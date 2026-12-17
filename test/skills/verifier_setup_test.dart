import "dart:convert";
import "dart:io";

import "package:entoli_core/model/cards/layout.dart";
import "package:entoli_core/model/frontmatter.dart";
import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;

/// The verifier-setup skill's script, run for real over a PATH the test lays
/// down, so it reads the same whatever the machine has installed.
void main() {
  final skill = p.absolute(
    "assets",
    "prompts",
    "projects",
    "default",
    "skills",
    "verifier-setup",
  );
  final script = p.join(skill, "scripts", "setup.sh");
  final layout = CardLayout.parse(
    File(p.join(skill, "ui", "setup.xml")).readAsStringSync(),
  );

  late Directory temp;
  late String stubs;
  late String bin;

  void stub(String name, String body) {
    final file = File(p.join(stubs, name))
      ..createSync(recursive: true)
      ..writeAsStringSync("#!/bin/sh\n$body\n");
    Process.runSync("chmod", ["+x", file.path]);
  }

  setUp(() {
    temp = Directory.systemTemp.createTempSync("verifier_setup_test_");
    stubs = p.join(temp.path, "stubs");
    bin = p.join(temp.path, "tools", "bin");
    for (final name in [
      "cat", "chmod", "dirname", "find", "grep", "head", "ln", "mkdir", //
      "mktemp", "mv", "rm", "tail", "tr",
    ]) {
      stub(name, 'PATH=/usr/bin:/bin exec $name "\$@"');
    }
    stub("uname", r'[ "$1" = -s ] && echo Linux || echo x86_64');
  });
  tearDown(() => temp.deleteSync(recursive: true));

  Future<ProcessResult> run([List<String> flags = const []]) => Process.run(
    "/bin/sh",
    [script, ...flags],
    environment: {
      "PATH": stubs,
      "ENTOLI_TOOLS_DIR": p.dirname(bin),
      "ENTOLI_CHAT_WORKSPACE": temp.path,
    },
    includeParentEnvironment: false,
  );

  Map<String, dynamic> card() =>
      jsonDecode(
            File(p.join(temp.path, "verifier-setup.json")).readAsStringSync(),
          )
          as Map<String, dynamic>;

  /// What the card says became of each tool.
  Map<String, String> outcomes() => {
    for (final tool in (card()["tools"] as List).cast<Map<String, dynamic>>())
      tool["name"] as String: [
        "ok",
        "failed",
        "skipped",
      ].singleWhere((state) => tool[state] == true),
  };

  /// A release download whose archive holds an esbmc.
  void stubRelease() {
    stub("curl", r'while [ "$1" != -o ]; do shift; done; echo zip > "$2"');
    stub("unzip", r'''
while [ "$1" != -d ]; do shift; done
mkdir -p "$2/release/bin"
printf '#!/bin/sh\necho "ESBMC version 8.9"\n' > "$2/release/bin/esbmc"''');
  }

  test("the preview has every field the card reads", () {
    final skillFile = File(p.join(skill, "SKILL.md")).readAsStringSync();
    final preview = Frontmatter.parse(skillFile).cards["setup"]!;
    expect(
      layout.missingFrom(jsonDecode(preview) as Map<String, dynamic>),
      isEmpty,
    );
  });

  test("one tool that fails does not stop the others", () async {
    stubRelease();
    stub("uv", 'echo "no \\"network\\"" >&2; exit 1');

    final result = await run();

    expect(result.exitCode, 0, reason: "${result.stderr}");
    expect(outcomes(), {
      "make": "failed",
      "ESBMC": "ok",
      "formal-lib": "failed",
    });
    expect(File(p.join(bin, "esbmc")).existsSync(), isTrue);
    expect(layout.missingFrom(card()), isEmpty);
    expect(result.stdout, contains('file "chat:verifier-setup.json"'));
  });

  test("a skipped tool is not installed", () async {
    stubRelease();
    stub("make", "echo GNU Make 4.4");

    await run(["--skip-esbmc", "--skip-formal-lib"]);

    expect(outcomes(), {
      "make": "ok",
      "ESBMC": "skipped",
      "formal-lib": "skipped",
    });
    expect(File(p.join(bin, "esbmc")).existsSync(), isFalse);
  });

  test("--check installs nothing", () async {
    stubRelease();

    final result = await run(["--check"]);

    expect(result.stdout, contains("esbmc: not installed"));
    expect(Directory(bin).existsSync(), isFalse);
  });
}
