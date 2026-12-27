import "dart:async";
import "dart:convert";
import "dart:io";

import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;
import "package:entoli_core/model/confinement.dart";
import "package:entoli_core/model/shell.dart";
import "package:entoli_shell/windows_sandbox.dart";

import "temp_dir.dart";

void main() {
  group("mxcRequest", () {
    test("writes only the grant, reads the profile, localhost alone", () {
      final sandbox = CommandSandbox(
        workspace: r"C:\Users\me\.config\entoli\projects\p\chats\c",
        tmp: r"C:\Users\me\.config\entoli\projects\p\chats\c\.entoli-tmp",
        home: r"C:\Users\me",
        extraWrites: [r"C:\tools\cargo"],
      );
      final request = mxcRequest(
        sandbox,
        cwd: r"C:\work",
        environment: {"FOO": "bar"},
        readOnly: [r"C:\Users\me"],
      );

      expect(request["version"], "1.0.0");
      expect(request["containment"], "processcontainer");
      expect(request["lifecycle"], {"destroyOnExit": true});

      final process = request["process"] as Map<String, Object?>;
      expect(process["cwd"], r"C:\work");
      expect(process["timeout"], 0);
      expect(process["inheritDefaultEnv"], true);
      expect(process["env"], contains("FOO=bar"));

      final filesystem = request["filesystem"] as Map<String, Object?>;
      expect(filesystem["readwritePaths"], sandbox.writes);
      expect(filesystem["readonlyPaths"], [r"C:\Users\me"]);

      expect(request["network"], {
        "egress": {"default": "deny"},
        "ingress": {"default": "deny", "hostLoopback": "allow"},
      });
    });

    test("opens egress and ingress when the sandbox asks for the network", () {
      final request = mxcRequest(
        CommandSandbox(workspace: r"C:\work", network: true),
        cwd: r"C:\work",
      );
      expect(request["network"], {
        "egress": {"default": "allow"},
        "ingress": {"default": "allow", "hostLoopback": "allow"},
      });
    });

    test("omits readonlyPaths where nothing is read-granted", () {
      final request = mxcRequest(
        CommandSandbox(workspace: r"C:\work"),
        cwd: r"C:\work",
      );
      final filesystem = request["filesystem"] as Map<String, Object?>;
      expect(filesystem.containsKey("readonlyPaths"), isFalse);
    });
  });

  group("mxcSupported", () {
    test("the base-container tier and no error is supported", () {
      expect(
        mxcSupported('{"tier":"base-container","warnings":[],"probes":{}}'),
        isTrue,
      );
    });

    test("an error, another tier or junk is unsupported", () {
      expect(
        mxcSupported('{"error":"no psec","warnings":[],"probes":{}}'),
        isFalse,
      );
      expect(mxcSupported('{"tier":"appcontainer","probes":{}}'), isFalse);
      expect(mxcSupported('{"warnings":[],"probes":{}}'), isFalse);
      expect(mxcSupported('{"tier":"","probes":{}}'), isFalse);
      expect(mxcSupported("not json"), isFalse);
      expect(mxcSupported("[]"), isFalse);
    });
  });

  group("WindowsSandboxHelper", () {
    test("prefixes wxc-exec with a policy outside the workspace", () async {
      final root = tempDir("entoli_wxc_");
      final exe = p.join(root.path, "wxc-exec.exe");
      File(exe).writeAsStringSync("");
      final workspace = p.join(root.path, "workspace");
      Directory(workspace).createSync();
      final tmp = p.join(root.path, "tmp");
      final home = p.join(root.path, "home");
      Directory(home).createSync();

      final helper = WindowsSandboxHelper(
        executable: exe,
        environment: {"ENTOLI_WXC": ""},
      );
      final prefix = await helper.prefixFor(
        CommandSandbox(workspace: workspace, tmp: tmp, home: home),
        environment: {"FOO": "bar"},
        cwd: workspace,
      );
      expect(prefix, isNotNull);
      expect(prefix![0], exe);
      expect(prefix[2], "--");
      expect(prefix.length, 3);
      expect(
        p.isWithin(workspace, prefix[1]),
        isFalse,
        reason: "the policy file carries the environment, not in the grant",
      );

      final policy = jsonDecode(File(prefix[1]).readAsStringSync());
      expect(policy["containment"], "processcontainer");
      final process = (policy as Map)["process"] as Map;
      expect(process["cwd"], workspace);
      expect(process["env"], contains("FOO=bar"));
      expect(process["env"], contains("TMPDIR=$tmp"));
      expect((policy["filesystem"] as Map)["readwritePaths"], [workspace, tmp]);
      expect((policy["filesystem"] as Map)["readonlyPaths"], [home]);

      await helper.release(prefix);
      expect(
        File(prefix[1]).existsSync(),
        isFalse,
        reason: "the policy file goes when the run is over",
      );
    });

    test("does without a tmp where the sandbox has none", () async {
      final root = tempDir("entoli_wxc_");
      final exe = p.join(root.path, "wxc-exec.exe");
      File(exe).writeAsStringSync("");
      final helper = WindowsSandboxHelper(
        executable: exe,
        environment: {"ENTOLI_WXC": ""},
      );
      final prefix = await helper.prefixFor(
        CommandSandbox(workspace: root.path),
        environment: const {},
        cwd: root.path,
      );
      expect(prefix, isNotNull);
      final policy = jsonDecode(File(prefix![1]).readAsStringSync()) as Map;
      expect(
        ((policy["process"] as Map)["env"] as List).where(
          (e) => "$e".startsWith("TMPDIR="),
        ),
        isEmpty,
      );
      await helper.release(prefix);
      expect(File(prefix[1]).existsSync(), isFalse);
    });

    test("fails closed where there is no exe", () async {
      final root = tempDir("entoli_wxc_");
      final helper = WindowsSandboxHelper(
        executable: p.join(root.path, "absent.exe"),
        environment: const {},
      );
      expect(
        await helper.prefixFor(
          CommandSandbox(workspace: root.path, tmp: p.join(root.path, "tmp")),
        ),
        isNull,
      );
    });

    test("reads ENTOLI_WXC when no exe was named", () {
      final root = tempDir("entoli_wxc_");
      final exe = p.join(root.path, "wxc-exec.exe");
      File(exe).writeAsStringSync("");
      final helper = WindowsSandboxHelper(environment: {"ENTOLI_WXC": exe});
      expect(helper.executable, exe);

      final missing = WindowsSandboxHelper(
        environment: {"ENTOLI_WXC": p.join(root.path, "absent.exe")},
      );
      expect(missing.executable, isNull);
    });

    test("asks wxc-exec --probe once and reads its answer", () async {
      final root = tempDir("entoli_wxc_");
      final exe = p.join(root.path, "wxc-exec.exe");
      File(exe).writeAsStringSync("");
      var calls = 0;
      final helper = WindowsSandboxHelper(
        executable: exe,
        environment: const {},
        start: (executable, arguments) async {
          calls++;
          expect(executable, exe);
          expect(arguments, ["--probe"]);
          return _probeProcess(
            '{"tier":"base-container","warnings":[],"probes":{}}',
          );
        },
      );
      expect(await helper.supported(), isTrue);
      expect(await helper.supported(), isTrue);
      expect(calls, 1);
    });

    test(
      "answers no without an exe, and asks again where it could not tell",
      () async {
        final root = tempDir("entoli_wxc_");
        final missing = WindowsSandboxHelper(
          executable: p.join(root.path, "absent.exe"),
          environment: const {},
        );
        expect(await missing.supported(), isFalse);

        final exe = p.join(root.path, "wxc-exec.exe");
        File(exe).writeAsStringSync("");
        var refused = 0;
        final refusing = WindowsSandboxHelper(
          executable: exe,
          environment: const {},
          start: (_, _) async {
            refused++;
            return _probeProcess('{"error":"no psec"}', exitCode: 1);
          },
        );
        expect(await refusing.supported(), isFalse);
        expect(await refusing.supported(), isFalse);
        expect(refused, 1, reason: "a refusal is the host's answer");

        var failed = 0;
        final failing = WindowsSandboxHelper(
          executable: exe,
          environment: const {},
          start: (_, _) async {
            failed++;
            throw ProcessException("wxc-exec.exe", const [], "boom");
          },
        );
        expect(await failing.supported(), isFalse);
        expect(await failing.supported(), isFalse);
        expect(
          failed,
          2,
          reason: "a probe that could not run is not an answer",
        );
      },
    );

    test("a probe that does not answer is killed and asked again", () async {
      final root = tempDir("entoli_wxc_");
      final exe = p.join(root.path, "wxc-exec.exe");
      File(exe).writeAsStringSync("");
      var killed = 0;
      final helper = WindowsSandboxHelper(
        executable: exe,
        environment: const {},
        probeTimeout: const Duration(milliseconds: 50),
        start: (_, _) async => _FakeProcess(
          exitCode: Completer<int>().future,
          stdout: StreamController<List<int>>().stream,
          onKill: () => killed++,
        ),
      );
      expect(await helper.supported(), isFalse);
      expect(killed, 1, reason: "a timed-out probe is ended, not left running");
      expect(await helper.supported(), isFalse);
      expect(killed, 2, reason: "a probe that could not answer is not cached");
    });
  });

  test("MXC confinement enforces the sandbox, a missing one does not", () {
    expect(Confinement.mxc.enforcesSandbox, isTrue);
    expect(Confinement.mxc.heldByOs, isFalse);
    expect(Confinement.none.enforcesSandbox, isFalse);
  });
}

/// A probe child that prints [stdout] and exits [exitCode].
_FakeProcess _probeProcess(String stdout, {int exitCode = 0}) => _FakeProcess(
  exitCode: Future.value(exitCode),
  stdout: Stream.value(utf8.encode(stdout)),
);

/// The child a probe starts, without a process: what it prints, how it exits
/// and whether it was killed.
class _FakeProcess implements Process {
  _FakeProcess({
    required this._exitCode,
    this._stdout = const Stream.empty(),
    this.onKill,
  });

  final Future<int> _exitCode;
  final Stream<List<int>> _stdout;
  final void Function()? onKill;

  @override
  Future<int> get exitCode => _exitCode;

  @override
  Stream<List<int>> get stdout => _stdout;

  @override
  Stream<List<int>> get stderr => const Stream.empty();

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    onKill?.call();
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
