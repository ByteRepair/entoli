import "dart:io";

import "package:file/local.dart";
import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;
import "package:entoli_core/model/sandbox_denials.dart";
import "package:entoli_shell/seatbelt.dart";
import "package:entoli_core/model/shell.dart";

import "temp_dir.dart";

void main() {
  // `sandbox-exec` is run for real: what Seatbelt denies is decided in the
  // kernel, and nothing short of it says whether the profile does what it
  // claims. Only a Mac has it.
  final skip = Platform.isMacOS ? null : "Seatbelt is macOS's";

  late Directory root;
  late String workspace;
  late String outside;

  setUp(() {
    root = tempDir("entoli_seatbelt_");
    workspace = p.join(root.path, "a workspace with 'quotes' (and parens)");
    outside = p.join(root.path, "outside");
    Directory(workspace).createSync();
    Directory(outside).createSync();
  });

  Future<ProcessResult> run(CommandSandbox sandbox, String script) async {
    final prefix = await SeatbeltSandboxHelper().prefixFor(sandbox);
    expect(prefix, isNotNull);
    return Process.run(prefix!.first, [
      ...prefix.skip(1),
      "/bin/bash",
      "-c",
      script,
    ]);
  }

  test("writes inside the grant and nowhere else, reading freely", () async {
    // The temp root is under /var, a symlink to /private/var: the grant only
    // matches because the helper resolves it.
    final result = await run(
      CommandSandbox(workspace: workspace),
      'echo in > "$workspace/in" && cat /etc/hosts >/dev/null && '
      'echo out > "$outside/out"',
    );

    expect(result.exitCode, isNot(0));
    expect(result.stderr, contains("Operation not permitted"));
    expect(File(p.join(workspace, "in")).readAsStringSync(), "in\n");
    expect(File(p.join(outside, "out")).existsSync(), isFalse);
  }, skip: skip);

  test("tmp and the extra writes are granted, a file as well as a "
      "directory", () async {
    final tmp = p.join(root.path, "tmp");
    final extraDir = p.join(root.path, "extra");
    final extraFile = p.join(outside, "granted.txt");
    Directory(tmp).createSync();
    Directory(extraDir).createSync();
    File(extraFile).writeAsStringSync("");

    final result = await run(
      CommandSandbox(
        workspace: workspace,
        tmp: tmp,
        extraWrites: [extraDir, extraFile],
      ),
      'echo t > "$tmp/t" && echo d > "$extraDir/d" && echo f > "$extraFile" '
      '&& echo x > /dev/null && echo n > "$outside/sibling"',
    );

    expect(result.exitCode, isNot(0));
    expect(File(p.join(tmp, "t")).existsSync(), isTrue);
    expect(File(p.join(extraDir, "d")).existsSync(), isTrue);
    expect(File(extraFile).readAsStringSync(), "f\n");
    expect(File(p.join(outside, "sibling")).existsSync(), isFalse);
  }, skip: skip);

  test("the kernel's refusal names the denied path, and a plain failure "
      "names none", () async {
    final sandbox = CommandSandbox(workspace: workspace);
    final denied = await run(sandbox, 'touch "$outside/new"');
    expect(
      sandboxDenials(
        const LocalFileSystem(),
        "${denied.stdout}${denied.stderr}",
        sandbox,
        cwd: workspace,
      ),
      [p.join(outside, "new")],
    );
    final failed = await run(
      sandbox,
      'cd "$outside" && grep -r nothing-here .',
    );
    expect(failed.exitCode, isNot(0));
    expect(
      sandboxDenials(
        const LocalFileSystem(),
        "${failed.stdout}${failed.stderr}",
        sandbox,
        cwd: outside,
      ),
      isEmpty,
    );
  }, skip: skip);

  /// Sends a datagram to an address of documentation, which nothing answers:
  /// the kernel refuses it or not, with no network needed to tell.
  const reachOut = "echo x > /dev/udp/192.0.2.1/9";

  test("localhost is open and the network is not, unless granted", () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    final accepted = server.first.then((socket) => socket.destroy());
    final sandbox = CommandSandbox(workspace: workspace);

    final local = await run(
      sandbox,
      "echo x > /dev/tcp/127.0.0.1/${server.port}",
    );
    expect(local.exitCode, 0, reason: "${local.stderr}");
    await accepted;

    final refused = await run(sandbox, reachOut);
    expect(refused.stderr, contains("Operation not permitted"));
    final granted = await run(sandbox.copyWith(network: true), reachOut);
    expect(granted.stderr, isNot(contains("Operation not permitted")));
  }, skip: skip);

  test("a unix socket opens inside the grant alone, the network or "
      "not", () async {
    final inside = p.join(root.path, "in");
    Directory(inside).createSync();
    for (final (directory, opens) in [(inside, true), (outside, false)]) {
      final server = await ServerSocket.bind(
        InternetAddress(p.join(directory, "s"), type: InternetAddressType.unix),
        0,
      );
      addTearDown(server.close);
      server.listen((socket) => socket.destroy());
      for (final network in [false, true]) {
        final result = await run(
          CommandSandbox(
            workspace: workspace,
            extraWrites: [inside],
            network: network,
          ),
          'nc -U "$directory/s" </dev/null',
        );
        expect(result.exitCode == 0, opens, reason: "$directory $network");
      }
    }
  }, skip: skip);

  test("a key agent's socket opens outside the grant, and a terminal's is "
      "refused inside it", () async {
    final home = p.join(root.path, "h");
    final ssh = Directory(p.join(home, ".ssh"))..createSync(recursive: true);
    File(
      p.join(ssh.path, "config"),
    ).writeAsStringSync('Host *\n  IdentityAgent "~/a b.sock"\n');
    final tmux = Directory(p.join(root.path, "tmux-1"))..createSync();
    for (final (path, opens) in [
      (p.join(home, "a b.sock"), true),
      (p.join(home, "env.sock"), true),
      (p.join(home, "other.sock"), false),
      (p.join(tmux.path, "default"), false),
    ]) {
      final server = await ServerSocket.bind(
        InternetAddress(path, type: InternetAddressType.unix),
        0,
      );
      addTearDown(server.close);
      server.listen((socket) => socket.destroy());
      final prefix = await SeatbeltSandboxHelper().prefixFor(
        CommandSandbox(workspace: workspace, extraWrites: [tmux.path]),
        environment: {"HOME": home, "SSH_AUTH_SOCK": p.join(home, "env.sock")},
      );
      final result = await Process.run(prefix!.first, [
        ...prefix.skip(1),
        "/bin/bash",
        "-c",
        'nc -U "$path" </dev/null',
      ]);
      expect(result.exitCode == 0, opens, reason: path);
    }
  }, skip: skip);

  test("only its own processes can be signalled", () async {
    final other = await Process.start("/bin/sleep", ["60"]);
    addTearDown(() => other.kill(ProcessSignal.sigkill));
    final result = await run(
      CommandSandbox(workspace: workspace),
      "sleep 60 & kill \$! && echo own; kill ${other.pid}",
    );
    expect(result.stdout, "own\n");
    expect(result.stderr, contains("Operation not permitted"));
  }, skip: skip);

  test("a missing binary fails closed", () async {
    final helper = SeatbeltSandboxHelper(binary: p.join(root.path, "none"));

    expect(await helper.prefixFor(CommandSandbox(workspace: workspace)), null);
  });

  test("a path not there yet resolves through its nearest ancestor", () {
    final real = Directory(root.path).resolveSymbolicLinksSync();

    expect(
      realPath(const LocalFileSystem(), p.join(root.path, "not", "yet")),
      p.join(real, "not", "yet"),
    );
  }, skip: skip);
}
