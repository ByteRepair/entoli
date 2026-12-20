import "dart:io";

import "package:entoli_core/agent/mcp/auth/mcp_sign_in.dart";
import "package:entoli_core/agent/mcp/mcp_connection.dart";
import "package:entoli_core/agent/mcp/protocol/mcp_session.dart";
import "package:entoli_core/agent/mcp/transport/http_transport.dart";
import "package:entoli_core/agent/mcp/transport/stdio_transport.dart";
import "package:entoli_core/model/app_secrets.dart";
import "package:entoli_core/model/mcp_server_config.dart";
import "package:entoli_shell/cli_guest.dart" show CliGuest;

/// This device's way to each server: HTTP signed in with what its sign-in
/// left, and a local program in the device's [CliGuest].
class AppMcpTransports implements McpTransports {
  AppMcpTransports({
    required this.secrets,
    required this.signIn,
    required this.guest,
    required this.workFolder,
  });

  final AppSecrets secrets;
  final McpSignIn signIn;

  /// Where a local server's program runs; null where the build has nowhere.
  final CliGuest? guest;

  /// Where a local server starts in a Linux of the app's own.
  final String workFolder;

  @override
  bool get runsLocal => guest != null;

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
    LocalMcpServer() => switch (guest) {
      final guest? => StdioMcpTransport(
        () => _start(server, guest),
        name: server.name,
      ),
      null => null,
    },
  };

  Map<String, String> _secrets(McpServerConfig server) => {
    for (final name in server.secretNames)
      name: secrets.mcpSecret(server.secretKeyOf(name)) ?? "",
  };

  Future<McpProcess> _start(LocalMcpServer server, CliGuest guest) async {
    final folder = server.directory ?? guest.startFolder(workFolder);
    if (server.directory == null) {
      await Directory(folder).create(recursive: true);
    }
    return guest.start(
      [server.command, ...server.arguments],
      cwd: folder,
      environment: {
        ...guest.environment(host: Platform.environment, linux: const {}),
        ..._secrets(server),
      },
      shared: [folder],
    );
  }
}
