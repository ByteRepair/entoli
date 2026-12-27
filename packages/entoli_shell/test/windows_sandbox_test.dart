import "dart:convert";
import "dart:io";

import "package:file/memory.dart";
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
        readOnly: [r"C:\Users\me\.ssh"],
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
      expect(filesystem["readonlyPaths"], [r"C:\Users\me\.ssh"]);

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

  group("homeReadOnlyPaths", () {
    test("grants the profile's entries except those holding a write", () {
      final fs = MemoryFileSystem(style: FileSystemStyle.windows);
      fs.directory(r"C:\Users\me\.ssh").createSync(recursive: true);
      fs.directory(r"C:\Users\me\Documents").createSync(recursive: true);
      fs
          .directory(r"C:\Users\me\.config\entoli\projects\p")
          .createSync(recursive: true);
      fs.file(r"C:\Users\me\.gitconfig").createSync();

      final found = homeReadOnlyPaths(fs, r"C:\Users\me", [
        r"C:\Users\me\.config\entoli\projects\p\chats\c",
      ]);

      expect(found, [
        r"C:\Users\me\.gitconfig",
        r"C:\Users\me\.ssh",
        r"C:\Users\me\Documents",
      ]);
    });

    test("grants nothing without a home or with one that is missing", () {
      final fs = MemoryFileSystem(style: FileSystemStyle.windows);
      expect(homeReadOnlyPaths(fs, null, const []), isEmpty);
      expect(homeReadOnlyPaths(fs, r"C:\Users\nobody", const []), isEmpty);
    });
  });

  group("WindowsSandboxHelper", () {
    test("prefixes wxc-exec with the policy file in tmp", () async {
      final root = tempDir("entoli_wxc_");
      final exe = p.join(root.path, "wxc-exec.exe");
      File(exe).writeAsStringSync("");
      final workspace = p.join(root.path, "workspace");
      Directory(workspace).createSync();
      final tmp = p.join(root.path, "tmp");

      final helper = WindowsSandboxHelper(
        executable: exe,
        environment: {"ENTOLI_WXC": ""},
      );
      final prefix = await helper.prefixFor(
        CommandSandbox(workspace: workspace, tmp: tmp, home: root.path),
        environment: {"FOO": "bar"},
        cwd: workspace,
      );

      expect(prefix, isNotNull);
      expect(prefix![0], exe);
      expect(prefix[2], "--");
      expect(prefix.length, 3);

      final policy = jsonDecode(File(prefix[1]).readAsStringSync());
      expect(policy["containment"], "processcontainer");
      final process = (policy as Map)["process"] as Map;
      expect(process["cwd"], workspace);
      expect(process["env"], contains("FOO=bar"));
      expect(process["env"], contains("TMPDIR=$tmp"));
      expect((policy["filesystem"] as Map)["readwritePaths"], [workspace, tmp]);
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
        run: (executable, arguments) async {
          calls++;
          expect(executable, exe);
          expect(arguments, ["--probe"]);
          return ProcessResult(
            0,
            0,
            '{"tier":"basecontainer","warnings":[],"probes":{}}',
            "",
          );
        },
      );
      expect(await helper.supported(), isTrue);
      expect(await helper.supported(), isTrue);
      expect(calls, 1);
    });

    test("is unsupported without an exe or when the probe fails", () async {
      final root = tempDir("entoli_wxc_");
      final missing = WindowsSandboxHelper(
        executable: p.join(root.path, "absent.exe"),
        environment: const {},
      );
      expect(await missing.supported(), isFalse);

      final exe = p.join(root.path, "wxc-exec.exe");
      File(exe).writeAsStringSync("");
      final refusing = WindowsSandboxHelper(
        executable: exe,
        environment: const {},
        run: (_, _) async => ProcessResult(0, 1, '{"error":"no psec"}', ""),
      );
      expect(await refusing.supported(), isFalse);

      final throwing = WindowsSandboxHelper(
        executable: exe,
        environment: const {},
        run: (_, _) async =>
            throw ProcessException("wxc-exec.exe", const [], "boom"),
      );
      expect(await throwing.supported(), isFalse);
    });
  });

  group("mxcSupported", () {
    test("a tier and no error is supported", () {
      expect(
        mxcSupported('{"tier":"basecontainer","warnings":[],"probes":{}}'),
        isTrue,
      );
    });

    test("an error, an absent tier or junk is unsupported", () {
      expect(
        mxcSupported('{"error":"no psec","warnings":[],"probes":{}}'),
        isFalse,
      );
      expect(mxcSupported('{"warnings":[],"probes":{}}'), isFalse);
      expect(mxcSupported('{"tier":"","probes":{}}'), isFalse);
      expect(mxcSupported("not json"), isFalse);
      expect(mxcSupported("[]"), isFalse);
    });
  });

  test("MXC confinement enforces the sandbox, a missing one does not", () {
    expect(Confinement.mxc.enforcesSandbox, isTrue);
    expect(Confinement.mxc.heldByOs, isFalse);
    expect(Confinement.none.enforcesSandbox, isFalse);
  });
}
