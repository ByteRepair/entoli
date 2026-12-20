import "dart:io";

import "package:entoli_core/agent/mcp/auth/mcp_sign_in.dart";
import "package:entoli_core/agent/mcp/mcp_connection.dart";
import "package:entoli_core/agent/mcp/protocol/mcp_session.dart";
import "package:entoli_core/agent/mcp/transport/http_transport.dart";
import "package:entoli_core/agent/mcp/transport/stdio_transport.dart";
import "package:entoli_core/model/app_secrets.dart";
import "package:entoli_core/model/mcp_server_config.dart";
import "package:entoli_shell/cli_guest.dart" show LaunchCli, launchProcess;
import "package:entoli_shell/executable_on_path.dart" show ExecutableOnPath;
import "package:entoli_shell/local_shell.dart" show LocalShell;

import "form_factor.dart";

/// This device's way to each server: HTTP signed in with what its sign-in
/// left, and on a desktop a local program.
class AppMcpTransports implements McpTransports {
  AppMcpTransports({
    required this.secrets,
    required this.signIn,
    required this.loginPath,
    this.launch = launchProcess,
  });

  final AppSecrets secrets;
  final McpSignIn signIn;

  /// The login shell's `PATH`, which a program started from the dock would
  /// otherwise miss; null keeps the inherited one.
  final String? loginPath;

  /// How this device starts a local program; a test names one that records
  /// what it was asked for.
  final LaunchCli launch;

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

  Future<McpProcess> _start(LocalMcpServer server) {
    final environment = <String, String>{
      ...Platform.environment,
      "PATH": ?loginPath,
      ..._secrets(server),
    };
    final workingDirectory =
        server.directory ??
        LocalShell.machineHomeDir() ??
        Directory.current.path;
    // A bare command is looked for on the PATH the program is given, since
    // the app's own may miss what the login shell adds. Relative PATH entries
    // are resolved where the program starts, as the OS will resolve them.
    final executable =
        ExecutableOnPath(
          server.command,
          environment,
          windows: isWindows,
          directory: workingDirectory,
        ).locate() ??
        server.command;
    return launch(
      executable,
      server.arguments,
      workingDirectory: workingDirectory,
      environment: environment,
    );
  }
}
