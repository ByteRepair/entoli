import "dart:io";

import "package:file/local.dart";
import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;
import "package:entoli_core/model/sandbox_denials.dart";
import "package:entoli_shell/landlock.dart";
import "package:entoli_core/model/shell.dart";

import "temp_dir.dart";

void main() {
  // The helper is compiled and run for real: the whole of what it denies is
  // decided in the kernel. Where the sandbox cannot be set up, every confined
  // assertion is skipped, except on CI, whose runner has to support it.
  late Directory cache;
  late Directory tmp;
  late LandlockSandboxHelper helper;

  /// Runs [script] through the helper, the way a confined command runs.
  late Future<({int code, String out, String err})> Function(
    String script, {
    CommandSandbox? sandboxOverride,
  })
  run0;

  setUpAll(() async {
    cache = tempDir("agent_chat_landlock_");
    tmp = Directory(p.join(cache.path, "tmp"))..createSync();
    final helper0 = LandlockSandboxHelper(cacheDir: cache.path);
    final sandbox = CommandSandbox(
      workspace: p.join(cache.path, "ws"),
      tmp: tmp.path,
    );
    Directory(sandbox.workspace).createSync();
    // The first prefix compiles the helper; a machine without the kernel or
    // the compiler answers null and every confined assertion is skipped.
    final prefix = await helper0.prefixFor(sandbox);
    helper = helper0;
    if (!Platform.isLinux) return;
    if (prefix == null) return;
    final probe = await Process.run(prefix.first, [
      ...prefix.skip(1),
      "/bin/true",
    ]);
    landlockUsable = probe.exitCode == 0;
    if (Platform.environment["CI"] != null) {
      expect(probe.exitCode, 0, reason: "${probe.stderr}");
    }
    // The helper's own shape: helper exec --workspace ... -- argv...
    Future<({int code, String out, String err})> confinedRun(
      String script, {
      CommandSandbox? sandboxOverride,
    }) async {
      final s = sandboxOverride ?? sandbox;
      final prefixNow = await helper.prefixFor(s);
      final result = await Process.start(
        prefixNow!.first,
        [...prefixNow.skip(1), "/bin/sh", "-c", script],
        workingDirectory: s.workspace,
        environment: {"PATH": "/usr/bin:/bin", "HOME": cache.path},
      );
      final out = StringBuffer();
      final err = StringBuffer();
      // Drained to completion rather than read after the exit code: the
      // process's exit event is not ordered after the last pipe chunk
      // through the event loop, and under load the tail of a pipe — the
      // "Permission denied" line, the last echo — loses that race. Both
      // futures together are the process being over.
      final drained = Future.wait([
        result.stdout
            .transform(const SystemEncoding().decoder)
            .forEach(out.write),
        result.stderr
            .transform(const SystemEncoding().decoder)
            .forEach(err.write),
      ]);
      final code = await result.exitCode;
      await drained;
      return (code: code, out: out.toString(), err: err.toString());
    }

    run0 = confinedRun;
  });

  test("the helper compiles once and is reused", () async {
    if (!Platform.isLinux) return;
    final sandbox = CommandSandbox(
      workspace: p.join(cache.path, "ws"),
      tmp: tmp.path,
    );
    final first = await helper.prefixFor(sandbox);
    final second = await helper.prefixFor(sandbox);
    expect(first, isNotNull);
    expect(second, first);
  });

  test("a write inside the workspace is allowed", () async {
    if (!landlockUsable) return;
    final r = await run0("echo test > written.txt");
    expect(r.code, 0, reason: "out=${r.out} err=${r.err}");
  });

  test("a write outside the workspace is denied by the kernel", () async {
    if (!landlockUsable) return;
    final outside = p.join(cache.path, "outside.txt");
    File(outside).writeAsStringSync("keep\n");
    final r = await run0("echo test > $outside");
    expect(r.err, contains("Permission denied"));
    expect(
      File(outside).readAsStringSync(),
      "keep\n",
      reason: "the denial took nothing away that was already there",
    );
  });

  test("the kernel's refusal names the denied path, and a plain failure "
      "names none", () async {
    if (!landlockUsable) return;
    final sandbox = CommandSandbox(
      workspace: p.join(cache.path, "ws"),
      tmp: tmp.path,
    );
    final outside = p.join(cache.path, "outside-denied.txt");
    final denied = await run0("touch $outside");
    expect(
      sandboxDenials(
        const LocalFileSystem(),
        denied.err,
        sandbox,
        cwd: sandbox.workspace,
      ),
      [outside],
    );
    final failed = await run0("false; grep -r nothing-here . ");
    expect(failed.code, isNot(0));
    expect(
      sandboxDenials(
        const LocalFileSystem(),
        failed.out + failed.err,
        sandbox,
        cwd: sandbox.workspace,
      ),
      isEmpty,
    );
  });

  test("reading outside the workspace is allowed", () async {
    if (!landlockUsable) return;
    final outside = p.join(cache.path, "outside.txt");
    File(outside).writeAsStringSync("readable\n");
    final r = await run0("cat $outside");
    expect(r.out, contains("readable"));
  });

  test("a write into HOME's profile files is denied", () async {
    if (!landlockUsable) return;
    final home = Directory(p.join(cache.path, "home"))..createSync();
    File(p.join(home.path, ".bashrc")).writeAsStringSync("orig\n");
    final r = await run0(
      "echo evil >> ${home.path}/.bashrc",
      sandboxOverride: CommandSandbox(
        workspace: p.join(cache.path, "ws"),
        tmp: tmp.path,
        home: home.path,
      ),
    );
    expect(r.err, contains("Permission denied"));
    expect(File(p.join(home.path, ".bashrc")).readAsStringSync(), "orig\n");
  });

  test("a command has a localhost of its own and no network", () async {
    if (!landlockUsable) return;
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    final own = await run0(
      "python3 -c 'import socket; s = socket.create_server((\"127.0.0.1\", 0)); "
      "socket.create_connection(s.getsockname()); print(\"own\")'",
    );
    expect(own.out, "own\n", reason: own.err);

    final connect = "bash -c 'echo x > /dev/tcp/127.0.0.1/${server.port}'";
    expect((await run0(connect)).code, isNot(0));
    final accepted = server.first.then((socket) => socket.destroy());
    final granted = await run0(
      connect,
      sandboxOverride: CommandSandbox(
        workspace: p.join(cache.path, "ws"),
        tmp: tmp.path,
        network: true,
      ),
    );
    expect(granted.code, 0, reason: granted.err);
    await accepted;
  });

  test("only its own processes can be signalled", () async {
    if (!landlockUsable) return;
    final other = await Process.start("sleep", ["60"]);
    addTearDown(() => other.kill(ProcessSignal.sigkill));
    final r = await run0("sleep 60 & kill \$! && echo own; kill ${other.pid}");
    expect(r.out, "own\n");
    expect(r.err, contains("not permitted"));
  });

  test("it is still the same user, and the user's bus is hidden", () async {
    if (!landlockUsable) return;
    final uid = (await Process.run("id", ["-u"])).stdout as String;
    final r = await run0("id -u; test ! -S /run/user/${uid.trim()}/bus");
    expect(r.out, uid);
    expect(r.code, 0);
  });

  test("a terminal left open outside cannot be reached", () async {
    if (!landlockUsable) return;
    // Where screen listens, in the home the commands here are given.
    final screens = Directory(p.join(cache.path, ".screen"))..createSync();
    File(p.join(screens.path, "session")).createSync();
    expect((await run0("ls -A ${screens.path}")).out, isEmpty);
  });

  test("a write into tmp is allowed", () async {
    if (!landlockUsable) return;
    final r = await run0("echo scratch > ${tmp.path}/x.txt");
    expect(r.code, 0);
  });

  test("git works inside the workspace", () async {
    if (!landlockUsable) return;
    final r = await run0(
      "cd ${p.join(cache.path, "ws")} && git init -q . 2>/dev/null; "
      "git -c user.email=t@t -c user.name=t commit -q --allow-empty -m x",
    );
    expect(r.code, 0, reason: "git needs /dev/null and a writable workspace");
  });

  test(
    "creating a file or a symlink outside the workspace is denied",
    () async {
      // A first draft of this ruleset left MAKE_REG and MAKE_SYM unhandled,
      // and an unhandled right is granted everywhere — a confined command
      // could create a symlink at a well-known path outside its boundary.
      if (!landlockUsable) return;
      final home = Directory(p.join(cache.path, "home"))..createSync();
      final r = await run0(
        "touch ${home.path}/new.txt; ln -s /etc/passwd ${home.path}/link",
        sandboxOverride: CommandSandbox(
          workspace: p.join(cache.path, "ws"),
          tmp: tmp.path,
          home: home.path,
        ),
      );
      expect(r.err, contains("Permission denied"));
      expect(
        File(p.join(home.path, "new.txt")).existsSync(),
        isFalse,
        reason: "a make outside the granted set is a refusal, not a hole",
      );
      expect(File(p.join(home.path, "link")).existsSync(), isFalse);
    },
  );

  test("a file and a symlink are created inside the workspace", () async {
    if (!landlockUsable) return;
    final r = await run0("touch in.txt && ln -s in.txt link && echo made");
    expect(r.out.trim(), "made");
  });

  test("an extra write root is granted and enforced", () async {
    if (!landlockUsable) return;
    final extra = Directory(p.join(cache.path, "extra"))..createSync();
    final home = Directory(p.join(cache.path, "home"))..createSync();
    final s = CommandSandbox(
      workspace: p.join(cache.path, "ws"),
      tmp: tmp.path,
      home: home.path,
      extraWrites: [extra.path],
    );
    final prefix = await helper.prefixFor(s);
    expect(prefix, contains("--write"));
    expect(prefix![prefix.indexOf("--write") + 1], extra.path);
    // Inside the extra root: granted.
    final granted = await Process.start(
      prefix.first,
      [...prefix.skip(1), "/bin/sh", "-c", "touch ${extra.path}/ok.txt"],
      workingDirectory: s.workspace,
      environment: {"PATH": "/usr/bin:/bin"},
    );
    expect(
      await granted.exitCode,
      0,
      reason: "the extra write root is granted like the workspace",
    );
    expect(File("${extra.path}/ok.txt").existsSync(), isTrue);
    // Outside it, still refused.
    final refused = await Process.start(
      prefix.first,
      [...prefix.skip(1), "/bin/sh", "-c", "touch ${home.path}/no.txt"],
      workingDirectory: s.workspace,
      environment: {"PATH": "/usr/bin:/bin"},
    );
    expect(
      await refused.exitCode,
      isNot(0),
      reason: "the extra root does not widen anything past itself",
    );

    // Without extra writes there is no --write in the prefix at all.
    final plain = await helper.prefixFor(
      CommandSandbox(workspace: p.join(cache.path, "ws"), tmp: tmp.path),
    );
    expect(plain, isNot(contains("--write")));
  });

  test("an extra write root that is a file grants the file's rights", () async {
    if (!landlockUsable) return;
    final home = Directory(p.join(cache.path, "home2"))..createSync();
    // A writable directory can name a file. The kernel refuses directory
    // rights on a
    // non-directory fd: every such grant used to fail with rc=91 and the
    // ruleset never came up, so the file gets the file rights alone.
    final file = File(p.join(home.path, "g.txt"))..writeAsStringSync("orig\n");
    final s = CommandSandbox(
      workspace: p.join(cache.path, "ws"),
      tmp: tmp.path,
      home: home.path,
      extraWrites: [file.path],
    );
    final prefix = await helper.prefixFor(s);
    expect(prefix, contains("--write"));
    // The file itself is writable, in place.
    final rewrote = await run0("echo new > ${file.path}", sandboxOverride: s);
    expect(rewrote.code, 0, reason: "the granted file is writable");
    expect(rewrote.out, isEmpty);
    expect(file.readAsStringSync(), "new\n");
    // Nothing else beside it: no sibling file, no new file in its directory.
    final sibling = await run0(
      "touch ${home.path}/sibling.txt",
      sandboxOverride: s,
    );
    expect(
      sibling.code,
      isNot(0),
      reason: "a file grant does not widen to its directory",
    );
    final fresh = await run0("touch ${file.path}.bak", sandboxOverride: s);
    expect(
      fresh.code,
      isNot(0),
      reason: "the file rights do not include creating one beside it",
    );
  });
}

/// Whether the helper is there on this machine. Set by `setUpAll`'s first
/// prefix build; every confined test is skipped where it is false, which is
/// what a kernel without Landlock or a machine without a compiler answers.
bool landlockUsable = false;

dynamic run0;
