import "dart:io";

import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;
import "package:entoli_core/model/shell.dart";
import "package:entoli_shell/local_shell.dart";
import "package:entoli_shell/sandbox_grants.dart" show systemTemps;
import "package:entoli_shell/windows_sandbox.dart";

import "temp_dir.dart";

/// A real confined command on a Windows host that has MXC's ProcessContainer
/// (`wxc-exec.exe` beside the app, or `ENTOLI_WXC`). Skipped where the host or
/// the helper is absent.
void main() {
  late Directory root;
  late String workspace;
  late WindowsSandboxHelper helper;
  late CommandSandbox sandbox;

  setUp(() async {
    root = tempDir("entoli_wxc_live_");
    workspace = p.join(root.path, "ws");
    Directory(workspace).createSync();
    helper = WindowsSandboxHelper();
    sandbox = CommandSandbox(
      workspace: workspace,
      tmp: p.join(workspace, ".entoli-tmp"),
      home: root.path,
      extraWrites: await systemTemps(),
    );
  });

  Future<ShellResult> run(String command, Duration timeout) async {
    final driver = LocalShell.hostDriver(sandboxHelper: helper);
    final shell = LocalShell(driver: ({String? project}) => driver);
    return shell
        .start(
          command,
          cwd: workspace,
          home: root.path,
          timeout: timeout,
          sandbox: sandbox,
        )
        .result;
  }

  test("passes the command's output and exit code through", () async {
    if (!Platform.isWindows || !await helper.supported()) return;
    final result = await run(
      "echo hello && exit 3",
      const Duration(seconds: 30),
    );
    expect(
      result.returnCode,
      3,
      reason: "out=${result.output} info=${result.exceptionInfo}",
    );
    expect(result.output, contains("hello"));
  });

  test("a timeout takes the children the command started with it", () async {
    if (!Platform.isWindows || !await helper.supported()) return;
    final marker = p.join(workspace, "alive.txt");
    final result = await run(
      '(sleep 2; echo alive > "$marker") & sleep 30',
      const Duration(milliseconds: 800),
    );
    expect(result.timedOut, isTrue);
    // A child that outlived the timeout would write the marker after its two
    // seconds; watch that window rather than sleep through it.
    final until = DateTime.now().add(const Duration(seconds: 5));
    while (DateTime.now().isBefore(until)) {
      expect(
        File(marker).existsSync(),
        isFalse,
        reason: "a child of the confined command outlived the timeout",
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  });
}
