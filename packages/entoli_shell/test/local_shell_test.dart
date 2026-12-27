import "dart:io";

import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;
import "package:entoli_core/agent/background_jobs.dart" show backgroundScript;
import "package:entoli_core/model/shell_job.dart" show backgroundLog;
import "package:entoli_shell/local_shell.dart";
import "package:entoli_shell/sandbox_grants.dart" show systemTemps;
import "package:entoli_shell/landlock.dart";
import "package:entoli_shell/seatbelt.dart";
import "package:entoli_core/model/shell.dart";
import "package:entoli_shell/shell_driver.dart";

import "temp_dir.dart";

List<String> _hostCommand(
  String _,
  String _, {
  List<String> readOnly = const [],
}) => const ["/bin/sh"];

/// Whether `setsid` is on PATH here.
bool _hasSetsid() {
  try {
    return Process.runSync("setsid", ["true"]).exitCode == 0;
  } catch (_) {
    return false;
  }
}

/// Why the tests whose command runs `setsid` itself to leave the run's group
/// cannot run here, or null where it is there.
final _skipWithoutSetsid = _hasSetsid()
    ? null
    : "no `setsid` on PATH to leave the group with";

/// Windows has no signals: a stop there is `taskkill /T`, so the
/// interrupt-and-kill contract has nothing to exercise.
final _skipOnWindows = Platform.isWindows
    ? "Windows has no signals: a stop is `taskkill /T`"
    : null;

/// Waits until [holds] says so, with a bound past which the test fails rather
/// than hangs; a fixed sleep is a bet on how fast a runner settles the shell
/// up.
Future<void> waitFor(bool Function() holds) async {
  for (var waited = 0; waited < 5000 && !holds(); waited += 10) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

/// Wait for [piece] to appear in what [run] has printed so far.
Future<void> printed(ShellRun run, String piece) async {
  final output = run.output!;
  await waitFor(() => (output.value ?? "").contains(piece));
  expect((output.value ?? ""), contains(piece));
}

/// Prints `started`, then sleeps, in a child shell with no INT trap of its own,
/// so a stop that lands between the two still ends it as 130.
const _startedThenSleeps = "sh -c 'echo started; exec sleep 30'";

void main() {
  /// The project workspace and, inside it, the chat's own — what the two
  /// arguments to `start` are on a real run.
  late Directory home;
  late Directory workspace;

  setUp(() {
    home = tempDir("agent_chat_shell_");
    workspace = Directory(p.join(home.path, "chats", "c1"))
      ..createSync(recursive: true);
    // The shell's cwd answers come back through getcwd, which resolves
    // /var/folders' symlink, so these expectations must be built from the
    // physical path.
    home = Directory(home.resolveSymbolicLinksSync());
    workspace = Directory(workspace.resolveSymbolicLinksSync());
  });

  Future<dynamic> run(
    String command, {
    Duration timeout = const Duration(seconds: 10),
    Map<String, String> env = const {},
  }) => LocalShell(environment: () => env)
      .start(command, cwd: workspace.path, home: home.path, timeout: timeout)
      .result;

  /// [command] under a short [timeout], in a shell a first command has already
  /// answered from, so the dispatcher's INT trap is up.
  Future<dynamic> runWarm(String command, {required Duration timeout}) async {
    final shell = LocalShell();
    ShellRun start(String line, Duration timeout) => shell.start(
      line,
      cwd: workspace.path,
      home: home.path,
      timeout: timeout,
    );
    await start("true", const Duration(seconds: 10)).result;
    return start(command, timeout).result;
  }

  test("reports output in order and the exit code, run in the workspace with "
      "the settings' variables and the machine's HOME", () async {
    File(p.join(workspace.path, "note.txt")).writeAsStringSync("here");
    final result = await run(
      r'cat note.txt; echo; echo "$MY_TOKEN|$PAGER $TERM|$HOME"; '
      r"echo err >&2; echo last; exit 3",
      env: {"MY_TOKEN": "abc123"},
    );

    expect(result.returnCode, 3);
    // PAGER and TERM are set so nothing waits for a keypress.
    expect(
      result.output,
      "here\nabc123|cat dumb|${Platform.environment["HOME"]}\nerr\nlast\n",
    );
    expect(result.exceptionInfo, isNull);
  });

  test("a command that overruns is interrupted and says so", () async {
    final result = await runWarm(
      "echo starting; sleep 30",
      timeout: const Duration(milliseconds: 300),
    );

    // A timeout is a Ctrl-C to the group, and the command dies as 130,
    // keeping what it printed before.
    expect(result.returnCode, 130);
    expect(result.output, "starting\n");
    expect(result.exceptionInfo, contains("timed out"));
    expect(result.timedOut, isTrue);
  }, skip: _skipOnWindows);

  test("what the command spawned is killed with it", () async {
    final marker = p.join(workspace.path, "survivor");
    final result = await runWarm(
      "(trap '' INT; sleep 4; touch $marker) & echo started; sleep 30",
      timeout: const Duration(milliseconds: 300),
    );

    expect(result.exceptionInfo, contains("timed out"));
    // The background child ignores the group's SIGINT, so only the SIGKILL a
    // timeout escalates to can reach it.
    await Future<void>.delayed(const Duration(seconds: 5));
    expect(File(marker).existsSync(), isFalse);
  }, skip: _skipOnWindows);

  test("stopping a background job takes what it started with it", () async {
    // The shape a background `bash` job runs in: the command streams to its
    // log, and the process it spawns — a server in the job's place — has to
    // go with the stop that ends the job.
    final marker = p.join(workspace.path, "survivor");
    final run = LocalShell().start(
      backgroundScript("c1", "echo started; sh -c 'sleep 2; touch $marker'"),
      cwd: workspace.path,
      home: home.path,
      timeout: const Duration(seconds: 30),
      oneShot: true,
    );
    final log = File(p.join(workspace.path, backgroundLog("c1")));
    String logged() => log.existsSync() ? log.readAsStringSync() : "";
    await waitFor(() => logged().contains("started"));
    expect(logged(), contains("started"));

    await run.kill();
    await run.result;

    await Future<void>.delayed(const Duration(seconds: 3));
    expect(
      File(marker).existsSync(),
      isFalse,
      reason: "the command the job spawned kept running after the stop",
    );
  }, skip: _skipOnWindows);

  test(
    "a child that escaped the group does not hold the result open",
    () async {
      final result = await runWarm(
        "setsid sleep 5 & echo started; sleep 5",
        timeout: const Duration(milliseconds: 300),
      ).timeout(const Duration(seconds: 4));

      expect(result.exceptionInfo, contains("timed out"));
      expect(result.output, "started\n");
    },
    skip: _skipWithoutSetsid,
  );

  test("nor does a daemon a command that exited left behind", () async {
    final result = await run(
      "setsid sleep 5 & echo started",
    ).timeout(const Duration(seconds: 4));

    expect(result.returnCode, 0);
    expect(result.output, "started\n");
  }, skip: _skipWithoutSetsid);

  test(
    "killing it early reports the interruption rather than an exit code",
    () async {
      final run = LocalShell().start(
        _startedThenSleeps,
        cwd: workspace.path,
        home: home.path,
        timeout: const Duration(seconds: 30),
      );
      // The kill is aimed at a command that is running: waiting on the output
      // it printed says so.
      await printed(run, "started");
      await run.kill();

      final result = await run.result;
      expect(result.returnCode, 130);
      expect(result.exceptionInfo, contains("interrupted"));
      // Stopped by someone, which no background job would have helped.
      expect(result.timedOut, isFalse);
    },
    skip: _skipOnWindows,
  );

  test(
    "a command that cannot start is a failed result, not a thrown one",
    () async {
      final result = await run("definitely-not-a-command");

      expect(result.returnCode, isNot(0));
      expect(result.output, contains("not found"));
    },
  );

  group("in one shell", () {
    /// The one session these tests share, so the second command sees the first.
    late LocalShell shell;
    late Directory sub;

    setUp(() {
      shell = LocalShell();
      sub = Directory(p.join(workspace.path, "sub"))..createSync();
    });

    ShellRun start(String command, {bool restart = false}) => shell.start(
      command,
      cwd: workspace.path,
      home: home.path,
      timeout: const Duration(seconds: 10),
      restart: restart,
    );

    test("a cd and an export stand when the command is done", () async {
      await start("cd sub && export MARK=one").result;
      final result = await start("pwd; echo \$MARK").result;

      expect(result.output, "${sub.path}\none\n");
      expect(result.cwd, sub.path);
    });

    test(
      "the place the shell is standing is what the composer is told",
      () async {
        final cwd = shell.sessionCwd(workspace.path);
        expect(cwd, isNotNull);
        expect(cwd!.value, workspace.path);

        await start("cd sub").result;

        expect(cwd.value, sub.path);
      },
    );

    test("a stop leaves the shell where it was", () async {
      final run = start("cd sub && $_startedThenSleeps");
      await printed(run, "started");
      await run.kill();

      final killed = await run.result;
      expect(killed.returnCode, 130);
      expect(killed.exceptionInfo, contains("interrupted"));

      // The interrupted command's cd went ahead of its sleep, so it stands.
      final after = await start("pwd").result;
      expect(after.returnCode, 0);
      expect(after.cwd, sub.path);
    }, skip: _skipOnWindows);

    test("a restart puts the shell back where it started", () async {
      await start("cd sub").result;
      final result = await start("pwd", restart: true).result;

      expect(result.output, "${workspace.path}\n");
      expect(result.cwd, workspace.path);
    });

    test("a change in what the shell runs under drops the exports a command "
        "left", () async {
      final first = LocalShell(environment: () => {"TOKEN": "one"});
      await first
          .start(
            "export LEFT=stale; echo ok",
            cwd: workspace.path,
            home: home.path,
            timeout: const Duration(seconds: 10),
          )
          .result;

      final next = LocalShell(environment: () => {"TOKEN": "two"});
      final result = await next
          .start(
            r'echo "$TOKEN:$LEFT"',
            cwd: workspace.path,
            home: home.path,
            timeout: const Duration(seconds: 10),
          )
          .result;

      expect(result.output, "two:\n");
    });

    test("what a command leaves the next is written in the workspace, and "
        "a restart drops it", () async {
      final state = p.join(workspace.path, ".entoli-shell");
      final cwdFile = File(p.join(state, "cwd"));
      final envFile = File(p.join(state, "env"));
      await start("cd sub && export MARK=one").result;
      expect(cwdFile.readAsStringSync().trim(), sub.path);
      expect(envFile.readAsStringSync(), contains("MARK"));

      await start("pwd", restart: true).result;
      expect(cwdFile.readAsStringSync().trim(), workspace.path);
      expect(envFile.readAsStringSync(), isNot(contains("MARK")));
    });

    test(
      "a command that exits takes the shell down, and the shell comes back",
      () async {
        final result = await start("echo hello; exit 3").result;
        expect(result.returnCode, 3);
        expect(result.output, "hello\n");

        // A command written while the shell is still dying is the one that
        // finds it gone; whatever follows it starts the shell again.
        await start("pwd").result;
        final after = await start("pwd").result;
        expect(after.returnCode, 0);
        expect(after.cwd, workspace.path);
      },
    );

    test("one-shot commands keep the old contract: fresh every time", () async {
      final a = shell
          .start(
            "cd sub && export MARK=one",
            cwd: workspace.path,
            home: home.path,
            timeout: const Duration(seconds: 10),
            oneShot: true,
          )
          .result;
      final b = await shell
          .start(
            "pwd; echo \$MARK",
            cwd: workspace.path,
            home: home.path,
            timeout: const Duration(seconds: 10),
            oneShot: true,
          )
          .result;
      await a;

      expect(b.output, "${workspace.path}\n\n");
      expect(b.cwd, isNull);
    });

    test("a one-shot command that reads its input reads nothing", () async {
      final result = await shell
          .start(
            "cat; echo after",
            cwd: workspace.path,
            home: home.path,
            timeout: const Duration(seconds: 10),
            oneShot: true,
          )
          .result
          .timeout(const Duration(seconds: 5));
      expect(result.returnCode, 0);
      expect(result.output, "after\n");
    });

    test("a background script writes its log, names its pid, and a child "
        "it leaves behind holds nothing of the run's", () async {
      final run = shell.start(
        backgroundScript("c1", "sleep 30 &\necho started"),
        cwd: workspace.path,
        home: home.path,
        timeout: const Duration(seconds: 10),
        oneShot: true,
      );
      final pid = await run.pid;
      final result = await run.result.timeout(const Duration(seconds: 5));

      expect(pid, isNotNull);
      expect(result.returnCode, 0);
      expect(result.output, isEmpty);
      expect(
        File(
          p.join(workspace.path, ".entoli-jobs", "c1.log"),
        ).readAsStringSync(),
        "started\n",
      );
    });

    test("closing a session closes the shell with it", () async {
      final cwd = shell.sessionCwd(workspace.path);
      await start("cd sub").result;
      expect(cwd!.value, sub.path);

      shell.closeSession(workspace.path);

      // What is asked again is a new bar, standing where the shell starts.
      final again = shell.sessionCwd(workspace.path);
      expect(again, isNot(cwd));
      expect(again!.value, workspace.path);
    });
  });

  group("the live view of a running command", () {
    test("grows as the command prints", () async {
      final shell = LocalShell();
      // The command holds after its first line until the test lets it go, so
      // "still running" is a state the test is in.
      final run = shell.start(
        "echo one; while [ ! -e go ]; do sleep 0.02; done; echo two; echo three",
        cwd: workspace.path,
        home: home.path,
        timeout: const Duration(seconds: 10),
      );
      final output = run.output!;

      await printed(run, "one");
      expect(output.value, isNot(contains("two")));
      File(p.join(workspace.path, "go")).writeAsStringSync("");

      final result = await run.result;
      expect(output.value, "one\ntwo\nthree\n");
      expect(result.output, "one\ntwo\nthree\n");
      shell.closeSession(workspace.path);
    });

    test(
      "a command the shell interrupted leaves the tail where it stopped",
      () async {
        final run = LocalShell().start(
          "echo started; sleep 30",
          cwd: workspace.path,
          home: home.path,
          timeout: const Duration(seconds: 30),
        );
        final output = run.output!;
        await printed(run, "started");
        await run.kill();
        await run.result;

        expect(output.value ?? "", contains("started"));
      },
    );

    test(
      "holds a fragment that could be a sentinel out of the live view",
      () async {
        // The sentinel's head is `\n@@E`; a command printing that fragment
        // leaves the live view holding it back until the next chunk proves it
        // ordinary.
        final result = await run(
          r'echo "before"; printf "\n@@E"; echo "after"',
        );

        expect(result.output, "before\n\n@@Eafter\n");
      },
    );

    test("the tail is bounded, and the whole is still in the result", () async {
      final shell = LocalShell();
      final run = shell.start(
        "seq 1 10000",
        cwd: workspace.path,
        home: home.path,
        timeout: const Duration(seconds: 30),
      );
      final output = run.output!;
      final result = await run.result;

      expect(output.value!.length, lessThanOrEqualTo(8192));
      expect(result.output.length, greaterThan(40000));
      shell.closeSession(workspace.path);
    });

    test("a one-shot run streams its output the same way", () async {
      final shell = LocalShell();
      final run = shell.start(
        "echo one; sleep 1; echo two",
        cwd: workspace.path,
        home: home.path,
        timeout: const Duration(seconds: 10),
        oneShot: true,
      );
      final output = run.output!;

      await printed(run, "one");

      final result = await run.result;
      expect((output.value ?? ""), contains("two"));
      expect(result.output, "one\ntwo\n");
    });
  });

  // The cwd may not be there when a command is first asked to stand in it (a
  // project workspace before any chat exists, or one deleted from the Files
  // app), and the shell makes it.
  group("a spawn cwd that is not there yet", () {
    test("a one-shot run creates it and runs", () async {
      final fresh = p.join(home.path, "not_yet");
      expect(Directory(fresh).existsSync(), isFalse);

      final result = await LocalShell()
          .start(
            "echo hi",
            cwd: fresh,
            home: home.path,
            timeout: const Duration(seconds: 5),
            oneShot: true,
          )
          .result;

      expect(result.returnCode, 0);
      expect(result.output, "hi\n");
      expect(Directory(fresh).existsSync(), isTrue);
    });

    test("a command recreates a deleted cwd", () async {
      final shell = LocalShell();
      final cwd = p.join(home.path, "session");
      Directory(cwd).createSync();
      await shell
          .start(
            "echo first",
            cwd: cwd,
            home: home.path,
            timeout: const Duration(seconds: 5),
          )
          .result;

      Directory(cwd).deleteSync(recursive: true);
      expect(Directory(cwd).existsSync(), isFalse);

      // `restart` drops the chat's state, and the spawn has to put the
      // directory back before standing in it again.
      final result = await shell
          .start(
            "echo second",
            cwd: cwd,
            home: home.path,
            timeout: const Duration(seconds: 5),
            restart: true,
          )
          .result;

      expect(result.returnCode, 0);
      expect(result.output, "second\n");
      expect(Directory(cwd).existsSync(), isTrue);
    });
  });

  test("the host driver answers for the machine, and for nothing where "
      "there is no shell", () {
    final driver = LocalShell.hostDriver(shell: () => "/bin/sh");

    expect(driver!.commandFor("", ""), ["/bin/sh"]);
    expect(driver.projectHome, isFalse);
    expect(LocalShell.hostDriver(shell: () => null), isNull);
  });

  test("what the home is is one answer: what composeEnvironment sets", () {
    final host = LocalShell(
      driver: ({String? project}) =>
          LocalShell.hostDriver(shell: () => "/bin/sh"),
    );
    expect(host.homeFor(home.path), Platform.environment["HOME"]);
    expect(host.machineHome, Platform.environment["HOME"]);

    final guest = LocalShell(
      driver: ({String? project}) => ShellDriver(
        commandFor: _hostCommand,
        environment: const {},
        projectHome: true,
        guestRoot: "/root",
        description: "guest",
      ),
    );
    expect(guest.homeFor(home.path), "/root");
  });

  test("a project's folder is offered where commands run on the host, and "
      "not in a guest or with no shell", () {
    LocalShell over(ShellDriver? driver) =>
        LocalShell(driver: ({String? project}) => driver);
    final host = LocalShell.hostDriver(shell: () => "/bin/sh");
    const guest = ShellDriver(
      commandFor: _hostCommand,
      environment: {},
      projectHome: true,
      guestRoot: "/root",
      description: "guest",
    );

    expect(over(host).projectFolders().offered, isTrue);
    expect(over(guest).projectFolders().offered, isFalse);
    expect(over(null).projectFolders().offered, isFalse);
  });

  group("inside a guest", () {
    /// What proot is on a device, faked with a prefix that really runs, ending
    /// in a shell.
    ShellDriver guest({Map<String, String> environment = const {}}) =>
        ShellDriver(
          commandFor: (_, _, {readOnly = const []}) => [
            "/usr/bin/env",
            "IN_GUEST=yes",
            "/bin/sh",
          ],
          environment: environment,
          projectHome: true,
          description:
              "Alpine Linux 3.24.1 (x86_64), in which apk installs "
              "things. It is running under proot, so filesystem-heavy commands "
              "are slower than they look",
        );

    Future<dynamic> inGuest(
      String command, {
      ShellDriver? driver,
      Map<String, String> settings = const {},
    }) =>
        LocalShell(
              environment: () => settings,
              driver: ({String? project}) => driver ?? guest(),
            )
            .start(
              command,
              cwd: workspace.path,
              home: home.path,
              timeout: const Duration(seconds: 10),
            )
            .result;

    test("runs under the driver, with its environment under the settings' and "
        "the project workspace as home", () async {
      final result = await inGuest(
        r'echo "$IN_GUEST|$IN_ALPINE|$LANG|$HOME"',
        driver: guest(environment: {"IN_ALPINE": "1", "LANG": "C.UTF-8"}),
        settings: {"LANG": "en_GB.UTF-8"},
      );

      expect(result.output.trim(), "yes|1|en_GB.UTF-8|${home.path}");
    });

    test("a home from settings still wins over the workspace", () async {
      final result = await inGuest(
        r'echo "$HOME"',
        settings: {"HOME": "/root"},
      );

      expect(result.output.trim(), "/root");
    });

    test(
      "brings its own shell, so a machine that has none can still run commands",
      () {
        expect(
          LocalShell(driver: ({String? project}) => guest()).canRunCommands,
          isTrue,
        );
        expect(
          LocalShell(driver: ({String? project}) => null).canRunCommands,
          isFalse,
        );
      },
    );

    test("an environment named beside the driver is the shell's base, so a "
        "host driver can point at a directory its tools sit in", () {
      final driver = LocalShell.hostDriver(
        shell: () => "/bin/sh",
        environment: const {"PATH": "/cache/tools/bin:/usr/bin"},
      );

      expect(driver!.environment["PATH"], "/cache/tools/bin:/usr/bin");
      // The toolset's own vars are still laid under it.
      final withTools = LocalShell.hostDriver(
        shell: () => "/bin/sh",
        environment: const {"PATH": "/cache/tools/bin"},
        tools: const Toolset(environment: {"TMPDIR": "/tmp/app"}),
      );
      expect(withTools!.environment, {
        "PATH": "/cache/tools/bin",
        "TMPDIR": "/tmp/app",
      });
    });
  });

  group("what a command runs under", () {
    const host = ShellDriver(
      commandFor: _hostCommand,
      environment: {"PAGER": "less", "GIT_EXEC_PATH": "/data/tools/libexec"},
      projectHome: false,
      description: "host",
    );

    test("the driver's environment is the base, over the defaults", () {
      final env = LocalShell.composeEnvironment(
        defaults: const {"PAGER": "cat", "TERM": "dumb"},
        driver: host,
        home: "/home",
        cwd: "/home/chats/c1",
        app: const {},
      );

      expect(env, {
        "PAGER": "less",
        "TERM": "dumb",
        "GIT_EXEC_PATH": "/data/tools/libexec",
        "ENTOLI_PROJECT_WORKSPACE": "/home",
        "ENTOLI_CHAT_WORKSPACE": "/home/chats/c1",
      });
      expect(env.containsKey("HOME"), isFalse);
    });

    // A script finds the workspaces by name in every project, in the words of
    // wherever it runs, and no setting can point them elsewhere.
    test("the workspaces are named, as the guest sees them inside one", () {
      final guest = ShellDriver(
        commandFor: _hostCommand,
        environment: const {},
        projectHome: true,
        guestRoot: "/root",
        description: "guest",
      );
      final inGuest = LocalShell.composeEnvironment(
        defaults: const {},
        driver: guest,
        home: "/data/projects/p/workspace",
        cwd: "/data/projects/p/workspace/chats/c1",
        app: const {"ENTOLI_PROJECT_WORKSPACE": "/elsewhere"},
      );
      expect(inGuest["ENTOLI_PROJECT_WORKSPACE"], "/root");
      expect(inGuest["ENTOLI_CHAT_WORKSPACE"], "/root/chats/c1");

      final onHost = LocalShell.composeEnvironment(
        defaults: const {},
        driver: host,
        home: "/data/projects/p/workspace",
        cwd: "/data/projects/p/workspace/chats/c1",
        app: const {},
      );
      expect(onHost["ENTOLI_PROJECT_WORKSPACE"], "/data/projects/p/workspace");
      expect(
        onHost["ENTOLI_CHAT_WORKSPACE"],
        "/data/projects/p/workspace/chats/c1",
      );
    });

    test("the app's variables win over the driver's, and the project's over "
        "the app's", () {
      // The project layer is how a project's variable beats a user's.
      final env = LocalShell.composeEnvironment(
        defaults: const {},
        driver: host,
        home: "/home",
        cwd: "/home/chats/c1",
        app: const {"PAGER": "most", "INSTALL_DIR": "/somewhere/else"},
        project: const {"INSTALL_DIR": "/cache/tools/bin"},
      );

      expect(env["PAGER"], "most");
      expect(env["INSTALL_DIR"], "/cache/tools/bin");
    });

    test("HOME is the workspace where the driver takes one, and the machine's "
        "own where it does not", () {
      final guest = ShellDriver(
        commandFor: _hostCommand,
        environment: const {},
        projectHome: true,
        description: "guest",
      );
      expect(
        LocalShell.composeEnvironment(
          defaults: const {},
          driver: guest,
          home: "/workspace",
          cwd: "/workspace/chats/c1",
          app: const {},
        )["HOME"],
        "/workspace",
      );
      expect(
        LocalShell.composeEnvironment(
          defaults: const {},
          driver: host,
          home: "/workspace",
          cwd: "/workspace/chats/c1",
          app: const {},
        ).containsKey("HOME"),
        isFalse,
      );
    });
  });

  group("resolving the shell", () {
    String? resolve(String path, Set<String> present) =>
        LocalShell.resolveShell(
          path: path,
          isExecutable: (candidate) => present.contains(candidate),
        );

    test(
      "bash off PATH first, then sh, then the fixed places, then nothing",
      () {
        expect(
          resolve("/usr/local/bin:/usr/bin", {
            "/usr/bin/bash",
            "/usr/local/bin/sh",
          }),
          "/usr/bin/bash",
        );
        expect(resolve("/a:/b", {"/a/bash", "/b/bash"}), "/a/bash");
        expect(resolve("/usr/bin", {"/usr/bin/sh"}), "/usr/bin/sh");
        // Android's, which no PATH of its own names.
        expect(resolve("", {"/system/bin/sh"}), "/system/bin/sh");
        expect(resolve("/usr/bin", const {}), isNull);
      },
    );

    test("on Windows: bash.exe off PATH past WSL's, then Git for Windows", () {
      String? win(String path, Set<String> present) => LocalShell.resolveShell(
        path: path,
        isExecutable: present.contains,
        windows: true,
        environment: const {
          "SystemRoot": r"C:\Windows",
          "ProgramFiles": r"C:\Program Files",
        },
      );

      expect(
        win(r"C:\Windows\System32;C:\msys\usr\bin", {
          r"C:\Windows\System32\bash.exe",
          r"C:\msys\usr\bin\bash.exe",
        }),
        r"C:\msys\usr\bin\bash.exe",
      );
      expect(
        win(r"C:\Windows\system32", {r"C:\Windows\system32\bash.exe"}),
        isNull,
      );
      expect(
        win("", {r"C:\Program Files\Git\bin\bash.exe"}),
        r"C:\Program Files\Git\bin\bash.exe",
      );
      expect(
        win(r"D:\Git\cmd", {r"D:\Git\cmd\git.exe", r"D:\Git\bin\bash.exe"}),
        r"D:\Git\bin\bash.exe",
      );
    });

    test(
      "and a command sent to it anyway fails rather than throwing",
      () async {
        final result = await LocalShell(driver: ({String? project}) => null)
            .start(
              "echo hi",
              cwd: workspace.path,
              home: home.path,
              timeout: const Duration(seconds: 1),
            )
            .result;

        expect(result.returnCode, -1);
        expect(result.exceptionInfo, contains("No shell"));
      },
    );
  });

  group("the sandbox's refusals", () {
    // The platform's real helper, since what is refused is the kernel's to say:
    // Seatbelt on a Mac, Landlock on Linux.
    late SandboxHelper helper;
    late CommandSandbox sandbox;
    late LocalShell shell;
    late String outside;
    setUp(() {
      helper = Platform.isMacOS
          ? SeatbeltSandboxHelper()
          : LandlockSandboxHelper(cacheDir: tempDir("agent_chat_ll_").path);
      sandbox = CommandSandbox(workspace: workspace.path);
      final driver = LocalShell.hostDriver(sandboxHelper: helper);
      shell = LocalShell(driver: ({String? project}) => driver);
      outside = (Directory(p.join(home.path, "repo"))..createSync()).path;
    });

    Future<ShellResult> run(String command) => shell
        .start(
          command,
          cwd: workspace.path,
          home: home.path,
          timeout: const Duration(seconds: 10),
          sandbox: sandbox,
        )
        .result;

    test("a refused write is named on the result; a plain failure names "
        "none", () async {
      if (await helper.prefixFor(sandbox) == null) return;
      final denied = p.join(outside, "new");
      final refused = await run("touch $denied");
      expect(refused.returnCode, isNot(0));
      expect(refused.violations, [denied]);

      final failed = await run("cd $outside && grep -r nothing-here .");
      expect(failed.returnCode, isNot(0));
      expect(failed.violations, isEmpty);
    }, skip: Platform.isMacOS || Platform.isLinux ? null : "no sandbox here");
  });

  group("a sandboxed command", () {
    // Landlock is where the deny is decided, so these run the real helper; a
    // machine without it skips the confined assertions.
    late LandlockSandboxHelper helper;
    setUp(() {
      helper = LandlockSandboxHelper(cacheDir: tempDir("agent_chat_ll_").path);
    });

    test("runs confined, and a write outside the grant fails", () async {
      final sandbox = CommandSandbox(workspace: workspace.path);
      final driver = LocalShell.hostDriver(sandboxHelper: helper);
      final shell = LocalShell(driver: ({String? project}) => driver);
      final outside = p.join(home.path, "outside.txt");
      File(outside).writeAsStringSync("keep\n");
      final result = await shell
          .start(
            "echo try > $outside",
            cwd: workspace.path,
            home: home.path,
            timeout: const Duration(seconds: 10),
            sandbox: sandbox,
          )
          .result;
      if (Platform.isLinux && await helper.prefixFor(sandbox) != null) {
        expect(
          result.returnCode,
          isNot(0),
          reason: "out=${result.output} info=${result.exceptionInfo}",
        );
        expect(File(outside).readAsStringSync(), "keep\n");
      } else {
        // Fail closed: no sandbox, no run.
        expect(result.returnCode, -1);
        expect(result.exceptionInfo, contains("sandbox"));
      }
    });

    test("a tmp the command was never told about is made and named", () async {
      // The sandbox grants a scratch directory beside the workspace, the
      // command learns of it through TMPDIR, and the spawn makes it because
      // the helper refuses a grant to a directory that is not there.
      final sandbox = CommandSandbox(
        workspace: workspace.path,
        tmp: p.join(workspace.path, ".entoli-tmp"),
      );
      final driver = LocalShell.hostDriver(sandboxHelper: helper);
      final shell = LocalShell(driver: ({String? project}) => driver);
      if (!Platform.isLinux || await helper.prefixFor(sandbox) == null) return;
      final result = await shell
          .start(
            r'echo "TMPDIR=$TMPDIR"; mktemp XXXXXX >/dev/null && echo done',
            cwd: workspace.path,
            home: home.path,
            timeout: const Duration(seconds: 10),
            sandbox: sandbox,
          )
          .result;
      expect(
        result.returnCode,
        0,
        reason: "out=${result.output} info=${result.exceptionInfo}",
      );
      expect(
        result.output,
        contains('TMPDIR=${sandbox.tmp}'),
        reason: "the command learns the scratch the sandbox granted it",
      );
      expect(
        Directory(sandbox.tmp!).existsSync(),
        isTrue,
        reason: "the tmp is made for the confined run",
      );
    });
  });

  group("a sandboxed command and the system's temp folders", () {
    // The tools that failed did not ask TMPDIR — macOS's mktemp prefers the
    // per-user folder, bash 3.2 puts a here document in /tmp — so the gate
    // grants [systemTemps].
    test("a here document and mktemp work away from the workspace", () async {
      final SandboxHelper? helper = Platform.isMacOS
          ? SeatbeltSandboxHelper()
          : Platform.isLinux
          ? LandlockSandboxHelper(cacheDir: tempDir("agent_chat_ll_tmp_").path)
          : null;
      final sandbox = CommandSandbox(
        workspace: workspace.path,
        tmp: p.join(workspace.path, ".entoli-tmp"),
        extraWrites: await systemTemps(),
      );
      if (helper == null || await helper.prefixFor(sandbox) == null) return;
      final driver = LocalShell.hostDriver(sandboxHelper: helper);
      final shell = LocalShell(driver: ({String? project}) => driver);
      final result = await shell
          .start(
            'cd / && rm "\$(mktemp)" && cat <<\'EOF\'\n'
            'here ok\n'
            'EOF\n',
            cwd: workspace.path,
            home: home.path,
            timeout: const Duration(seconds: 10),
            sandbox: sandbox,
          )
          .result;
      expect(
        result.returnCode,
        0,
        reason: "out=${result.output} info=${result.exceptionInfo}",
      );
      expect(result.output, contains("here ok"));
    });
  });

  group("one working directory per chat", () {
    // What is pinned here is where a run starts and what it reports, not the
    // confinement, so the helper confines nothing.
    late LocalShell shell;
    late _PassThrough helper;
    late Directory sub;
    const sandbox = CommandSandbox(workspace: "/");

    setUp(() {
      helper = _PassThrough();
      final driver = LocalShell.hostDriver(sandboxHelper: helper);
      shell = LocalShell(driver: ({String? project}) => driver);
      sub = Directory(p.join(workspace.path, "sub"))..createSync();
    });

    Future<ShellResult> run(
      String command, {
      bool sandboxed = true,
      bool restart = false,
    }) => shell
        .start(
          command,
          cwd: workspace.path,
          home: home.path,
          timeout: const Duration(seconds: 10),
          sandbox: sandboxed ? sandbox : null,
          restart: restart,
        )
        .result;

    test("a sandboxed cd is where the next sandboxed command starts", () async {
      final moved = await run("cd sub");
      expect(moved.cwd, sub.path);
      expect(
        moved.output,
        isEmpty,
        reason: "the report is cut from the output",
      );

      final next = await run("pwd");
      expect(next.output, "${sub.path}\n");
      expect(shell.standingIn(workspace.path), sub.path);
    });

    test(
      "and where the session shell runs next, and back the other way",
      () async {
        await run("cd sub");
        final session = await run("pwd", sandboxed: false);
        expect(session.output, "${sub.path}\n");

        await run("cd ..", sandboxed: false);
        final sandboxed = await run("pwd");
        expect(sandboxed.output, "${workspace.path}\n");
      },
    );

    test("a sandboxed command's exports stay its own", () async {
      await run("export MARK=one");
      final next = await run(r"echo ${MARK:-unset}");
      expect(next.output, "unset\n");
    });

    test("what the helper built for a run is released when it ends", () async {
      await run("true");
      expect(helper.released, [
        ["/usr/bin/env"],
      ]);
    });

    test(
      "a command that exits still says where it was, and keeps its code",
      () async {
        final result = await run("cd sub; exit 3");
        expect(result.returnCode, 3);
        expect(result.cwd, sub.path);
      },
    );

    test("a restart puts the chat back in the workspace", () async {
      await run("cd sub");
      final result = await run("pwd", sandboxed: false, restart: true);
      expect(result.output, "${workspace.path}\n");
      expect(shell.standingIn(workspace.path), workspace.path);
    });

    test(
      "a run moved to the background leaves the chat where it stood",
      () async {
        await run("cd sub");
        final moving = shell.start(
          "cd ..",
          cwd: workspace.path,
          home: home.path,
          timeout: const Duration(seconds: 10),
        );
        (moving as DisownableRun).disown();
        await moving.result;

        expect(shell.standingIn(workspace.path), sub.path);
        expect((await run("pwd")).output, "${sub.path}\n");
      },
    );

    test("a background job starts where the commands stand", () async {
      await run("cd sub");
      await shell
          .start(
            backgroundScript(
              "c1",
              "pwd",
              startIn: shell.standingIn(workspace.path),
            ),
            cwd: workspace.path,
            home: home.path,
            timeout: const Duration(seconds: 10),
            oneShot: true,
          )
          .result;
      expect(
        File(
          p.join(workspace.path, ".entoli-jobs", "c1.log"),
        ).readAsStringSync(),
        "${sub.path}\n",
        reason: "the log is still the workspace's; the job ran in sub",
      );
    });
  });
}

/// A sandbox helper that confines nothing, for tests about where a confined
/// run starts rather than what it may write.
class _PassThrough implements ReleasingSandboxHelper {
  final released = <List<String>>[];

  @override
  Future<List<String>?> prefixFor(
    CommandSandbox sandbox, {
    Map<String, String> environment = const {},
    String? cwd,
  }) async => ["/usr/bin/env"];

  @override
  Future<void> release(List<String> prefix) async => released.add(prefix);
}
