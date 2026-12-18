import "dart:io";

import "package:entoli_core/agent/mcp/auth/mcp_sign_in.dart";
import "package:entoli_core/agent/mcp/mcp_connection.dart";
import "package:entoli_core/agent/mcp/protocol/mcp_session.dart";
import "package:entoli_core/agent/mcp/transport/http_transport.dart";
import "package:entoli_core/agent/mcp/transport/stdio_transport.dart";
import "package:entoli_core/model/app_secrets.dart";
import "package:entoli_core/model/mcp_server_config.dart";
import "package:entoli_shell/cli_guest.dart" show CliProcess, launchProcess;

import "form_factor.dart";

/// This device's way to each server: HTTP signed in with what its sign-in
/// left, and on a desktop a local program.
class AppMcpTransports implements McpTransports {
  AppMcpTransports({
    required this.secrets,
    required this.signIn,
    required this.loginPath,
  });

  final AppSecrets secrets;
  final McpSignIn signIn;

  /// The login shell's `PATH`, which a program started from the dock would
  /// otherwise miss; null keeps the inherited one.
  final String? loginPath;

  @override
  bool get runsLocal => isDesktop;

  @override
  McpTransport? transportTo(McpServerConfig server) => switch (server) {
    RemoteMcpServer() => HttpMcpTransport(
      server.url,
      headers: _secrets(server),
      credentials: OAuthMcpCredentials(
        server: server.id,
        vault: SecretMcpTokenVault(secrets),
        signIn: signIn,
      ),
    ),
    LocalMcpServer() when runsLocal => StdioMcpTransport(
      () => _start(server),
      name: server.name,
    ),
    LocalMcpServer() => null,
  };

  Map<String, String> _secrets(McpServerConfig server) => {
    for (final name in server.secretNames)
      name: secrets.mcpSecret(server.secretKeyOf(name)) ?? "",
  };

  Future<McpProcess> _start(LocalMcpServer server) async => _Program(
    await launchProcess(
      server.command,
      server.arguments,
      workingDirectory:
          server.directory ??
          Platform.environment["HOME"] ??
          Platform.environment["USERPROFILE"] ??
          Directory.current.path,
      environment: {
        ...Platform.environment,
        "PATH": ?loginPath,
        ..._secrets(server),
      },
    ),
  );
}

class _Program implements McpProcess {
  _Program(this._process);

  final CliProcess _process;

  @override
  Stream<String> get lines => _process.lines;

  @override
  Stream<String> get errors => _process.errors;

  @override
  void writeLine(String line) => _process.writeLine(line);

  @override
  Future<void> closeInput() => _process.closeInput();

  @override
  Future<int> get exitCode => _process.exitCode;

  @override
  void kill({bool force = false}) => _process.kill(force: force);
}
