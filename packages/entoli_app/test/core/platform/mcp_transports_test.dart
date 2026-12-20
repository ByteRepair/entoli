import "dart:io";

import "package:entoli_app/core/platform/mcp_transports.dart";
import "package:entoli_core/agent/mcp/auth/mcp_sign_in.dart";
import "package:entoli_core/agent/mcp/protocol/mcp_session.dart";
import "package:entoli_core/model/app_secrets.dart";
import "package:entoli_core/model/mcp_server_config.dart";
import "package:entoli_shell/cli_guest.dart" show CliProcess;
import "package:flutter/foundation.dart"
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import "package:flutter_test/flutter_test.dart";
import "package:http/testing.dart";
import "package:path/path.dart" as p;

import "../../fakes.dart";

class _NoRedirects implements McpRedirectCatcher {
  @override
  Future<McpRedirect> open() => throw UnimplementedError();
}

/// What a start asked for, and a program that quietly runs.
class _Launcher {
  final calls =
      <
        ({
          String executable,
          List<String> arguments,
          String workingDirectory,
          Map<String, String> environment,
        })
      >[];

  Future<CliProcess> call(
    String executable,
    List<String> arguments, {
    required String workingDirectory,
    required Map<String, String> environment,
  }) async {
    calls.add((
      executable: executable,
      arguments: arguments,
      workingDirectory: workingDirectory,
      environment: environment,
    ));
    return FakeCliProcess(arguments);
  }
}

void main() {
  setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.macOS);
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test(
    "a local server's bare command is found on the login PATH it is given",
    () async {
      final root = Directory.systemTemp.createTempSync("mcp_transports_");
      addTearDown(() => root.deleteSync(recursive: true));
      final bin = Directory(p.join(root.path, "bin"))..createSync();
      final bunx = File(p.join(bin.path, "bunx"))..writeAsStringSync("");
      if (!Platform.isWindows) {
        final chmod = Process.runSync("chmod", ["+x", bunx.path]);
        if (chmod.exitCode != 0) {
          throw StateError("chmod failed for ${bunx.path}: ${chmod.stderr}");
        }
      }
      const loginPath = "bin";

      final launcher = _Launcher();
      final transports = AppMcpTransports(
        secrets: AppSecrets(FakeSecretStore()),
        signIn: McpSignIn(
          httpClient: MockClient((_) => throw UnimplementedError()),
          launcher: FakeLinkLauncher(),
          catcher: _NoRedirects(),
        ),
        loginPath: loginPath,
        launch: launcher.call,
      );
      final transport = transports.transportTo(
        LocalMcpServer(
          id: "id",
          name: "playcanvas",
          command: "bunx",
          arguments: const ["@playcanvas/editor-mcp-server"],
          directory: root.path,
        ),
      )!;

      final sent = transport
          .send(
            const McpOutgoing(
              id: 1,
              method: "tools/list",
              params: {},
              framing: McpFraming(version: "2026-07-28"),
            ),
          )
          .listen((_) {});
      addTearDown(() async {
        await sent.cancel();
        await transport.close();
      });
      await pumpEventQueue();

      expect(launcher.calls.single.executable, bunx.path);
      expect(launcher.calls.single.workingDirectory, root.path);
      expect(launcher.calls.single.environment["PATH"], loginPath);
    },
  );
}
