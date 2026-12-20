import "dart:async";
import "dart:io";

import "package:entoli_app/core/platform/mcp_transports.dart";
import "package:entoli_core/agent/mcp/auth/mcp_sign_in.dart";
import "package:entoli_core/agent/mcp/protocol/mcp_session.dart";
import "package:entoli_core/model/app_secrets.dart";
import "package:entoli_core/model/link_launcher.dart";
import "package:entoli_core/model/mcp_server_config.dart";
import "package:entoli_shell/cli_guest.dart" show CliProcess;
import "package:flutter/foundation.dart"
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import "package:flutter_test/flutter_test.dart";
import "package:http/testing.dart";
import "package:path/path.dart" as p;

import "../../fakes.dart";

class _NoLinks implements LinkLauncher {
  @override
  Future<bool> openExternal(Uri url) => throw UnimplementedError();

  @override
  Future<bool> openInAppBrowser(Uri url) => throw UnimplementedError();
}

class _NoRedirects implements McpRedirectCatcher {
  @override
  Future<McpRedirect> open() => throw UnimplementedError();
}

class _Program implements CliProcess {
  final _lines = StreamController<String>();
  final _exit = Completer<int>();

  @override
  Stream<String> get lines => _lines.stream;

  @override
  Stream<String> get errors => const Stream.empty();

  @override
  void write(String text) {}

  @override
  void writeLine(String line) {}

  @override
  Future<void> closeInput() async {
    _exit.complete(0);
    await _lines.close();
  }

  @override
  Future<int> get exitCode => _exit.future;

  @override
  void kill({bool force = false}) {}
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
    return _Program();
  }
}

void main() {
  test(
    "a local server's bare command is found on the login PATH it is given",
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      final root = Directory.systemTemp.createTempSync("mcp_transports_");
      addTearDown(() => root.deleteSync(recursive: true));
      final bin = Directory(p.join(root.path, "bin"))..createSync();
      final bunx = File(p.join(bin.path, "bunx"))..writeAsStringSync("");
      final loginPath = "/usr/bin:${bin.path}";

      final launcher = _Launcher();
      final transports = AppMcpTransports(
        secrets: AppSecrets(FakeSecretStore()),
        signIn: McpSignIn(
          httpClient: MockClient((_) => throw UnimplementedError()),
          launcher: _NoLinks(),
          catcher: _NoRedirects(),
        ),
        loginPath: loginPath,
        launch: launcher.call,
      );
      final transport = transports.transportTo(
        const LocalMcpServer(
          id: "id",
          name: "playcanvas",
          command: "bunx",
          arguments: ["@playcanvas/editor-mcp-server"],
        ),
      )!;

      final sent = transport
          .send(const McpOutgoing(id: 1, method: "tools/list", params: {}))
          .listen((_) {});
      await pumpEventQueue();

      expect(launcher.calls.single.executable, bunx.path);
      expect(launcher.calls.single.environment["PATH"], loginPath);

      await sent.cancel();
      await transport.close();
      debugDefaultTargetPlatformOverride = null;
    },
  );
}
