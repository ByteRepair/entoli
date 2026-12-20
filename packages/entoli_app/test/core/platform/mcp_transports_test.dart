import "dart:io";

import "package:entoli_app/core/platform/mcp_transports.dart";
import "package:entoli_core/agent/mcp/auth/mcp_sign_in.dart";
import "package:entoli_core/agent/mcp/protocol/mcp_session.dart";
import "package:entoli_core/model/app_secrets.dart";
import "package:entoli_core/model/mcp_server_config.dart";
import "package:entoli_shell/cli_guest.dart";
import "package:entoli_shell/file_modes.dart" show makeExecutable;
import "package:entoli_shell/ish_pipe.dart" show IshCliGuest;
import "package:flutter_test/flutter_test.dart";
import "package:http/testing.dart";
import "package:path/path.dart" as p;

import "../../fakes.dart";
import "../../harness.dart" show tempDir;

class _NoRedirects implements McpRedirectCatcher {
  @override
  Future<McpRedirect> open() => throw UnimplementedError();
}

typedef _Start = ({
  List<String> argv,
  String cwd,
  Map<String, String> environment,
  List<String> shared,
});

/// A phone's Linux that records what it was asked to start.
class _Phone extends IshCliGuest {
  _Phone() : super(rootfsDir: () => "/linux", dataDir: "/data");

  final starts = <_Start>[];

  @override
  Future<CliProcess> spawn(
    List<String> argv, {
    required String cwd,
    required Map<String, String> environment,
    required List<String> shared,
    required bool terminal,
  }) async {
    starts.add((
      argv: argv,
      cwd: cwd,
      environment: environment,
      shared: shared,
    ));
    return FakeCliProcess(argv);
  }
}

AppMcpTransports _transports(CliGuest? guest, {String workFolder = "/work"}) =>
    AppMcpTransports(
      secrets: AppSecrets(FakeSecretStore()),
      signIn: McpSignIn(
        httpClient: MockClient((_) => throw UnimplementedError()),
        launcher: FakeLinkLauncher(),
        catcher: _NoRedirects(),
      ),
      guest: guest,
      workFolder: workFolder,
    );

LocalMcpServer _server({String? directory}) => LocalMcpServer(
  id: "id",
  name: "playcanvas",
  command: "bunx",
  arguments: const ["@playcanvas/editor-mcp-server"],
  directory: directory,
);

/// Has [transport] start its program, which its first message does.
Future<void> _start(McpTransport transport) async {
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
  addTearDown(sent.cancel);
  await pumpEventQueue();
}

void main() {
  test("a desktop finds a bare command on the PATH the program gets", () async {
    final root = tempDir("mcp_transports_");
    final bunx = File(p.join(root.path, "bin", "bunx"))
      ..createSync(recursive: true);
    makeExecutable(bunx.path);

    final launched = <(String, List<String>, String, String?)>[];
    final guest = HostCliGuest(
      loginPath: "bin",
      launch:
          (
            executable,
            arguments, {
            required workingDirectory,
            required environment,
          }) async {
            launched.add((
              executable,
              arguments,
              workingDirectory,
              environment["PATH"],
            ));
            return FakeCliProcess(arguments);
          },
    );
    await _start(
      _transports(guest).transportTo(_server(directory: root.path))!,
    );

    final (executable, arguments, folder, path) = launched.single;
    expect(executable, bunx.path);
    expect(arguments, ["@playcanvas/editor-mcp-server"]);
    expect(folder, root.path);
    expect(path, "bin");
  });

  test(
    "a phone runs it in its Linux, with none of the app's environment",
    () async {
      final work = p.join(tempDir("mcp_transports_").path, "mcp");
      final phone = _Phone();
      final transports = _transports(phone, workFolder: work);
      expect(transports.runsLocal, isTrue);

      await _start(transports.transportTo(_server())!);

      final start = phone.starts.single;
      expect(start.argv, ["bunx", "@playcanvas/editor-mcp-server"]);
      expect(start.cwd, work);
      expect(start.shared, [work]);
      expect(Directory(work).existsSync(), isTrue);
      expect(start.environment, LinuxCliGuest.basics);
    },
  );

  test("a build with nowhere to run a program reaches no local server", () {
    final transports = _transports(null);
    expect(transports.runsLocal, isFalse);
    expect(transports.transportTo(_server()), isNull);
  });
}
