import "package:entoli_core/model/formatting.dart" show nonBlank;
import "package:entoli_core/model/mcp_server_config.dart";

/// Which kind of server a draft is.
enum McpServerKindChoice { remote, local }

/// Why a draft cannot be saved yet.
enum McpDraftProblem { nameInvalid, nameTaken, urlInvalid, commandMissing }

/// A server's form as it is being filled in: what becomes its configuration
/// and its secrets on Save.
class McpServerDraft {
  McpServerDraft.fresh()
    : id = McpServerConfig.newId(),
      enabled = true,
      kind = McpServerKindChoice.remote,
      secrets = {};

  McpServerDraft.of(
    McpServerConfig server, {
    required String? Function(String name) secretOf,
    String? clientSecret,
  }) : id = server.id,
       enabled = server.enabled,
       name = server.name,
       note = server.note ?? "",
       protocolVersion = server.protocolVersion,
       kind = switch (server) {
         RemoteMcpServer() => McpServerKindChoice.remote,
         LocalMcpServer() => McpServerKindChoice.local,
       },
       secrets = {
         for (final name in server.secretNames) name: secretOf(name) ?? "",
       } {
    switch (server) {
      case RemoteMcpServer():
        url = "${server.url}";
        clientId = server.clientId ?? "";
        this.clientSecret = clientSecret ?? "";
      case LocalMcpServer():
        command = server.command;
        arguments = server.arguments.join("\n");
        directory = server.directory;
    }
  }

  final String id;
  final bool enabled;
  McpServerKindChoice kind;
  String name = "";
  String note = "";
  String url = "";
  String clientId = "";
  String clientSecret = "";
  String command = "";

  /// One argument a line, so one may hold spaces.
  String arguments = "";
  String? directory;

  /// The protocol version the server is spoken to in, or null to find out.
  String? protocolVersion;

  /// The headers of a remote server or the variables of a local one, by
  /// name, their values as typed.
  Map<String, String> secrets;

  /// What stops a save, where [isFree] says whether a name is not taken
  /// already.
  McpDraftProblem? problem(bool Function(String name) isFree) {
    if (!isMcpServerName(name)) return McpDraftProblem.nameInvalid;
    if (!isFree(name)) return McpDraftProblem.nameTaken;
    return switch (kind) {
      McpServerKindChoice.remote when !_validUrl => McpDraftProblem.urlInvalid,
      McpServerKindChoice.local when command.trim().isEmpty =>
        McpDraftProblem.commandMissing,
      _ => null,
    };
  }

  bool get _validUrl => isMcpServerUrl(url);

  /// The configuration the draft saves as.
  McpServerConfig get config {
    final note = nonBlank(this.note);
    return switch (kind) {
      McpServerKindChoice.remote => RemoteMcpServer(
        id: id,
        name: name,
        enabled: enabled,
        note: note,
        protocolVersion: protocolVersion,
        url: Uri.parse(url.trim()),
        headers: secrets.keys.toList(),
        clientId: nonBlank(clientId),
      ),
      McpServerKindChoice.local => LocalMcpServer(
        id: id,
        name: name,
        enabled: enabled,
        note: note,
        protocolVersion: protocolVersion,
        command: command.trim(),
        arguments: [
          for (final line in arguments.split("\n"))
            if (line.trim().isNotEmpty) line.trim(),
        ],
        variables: secrets.keys.toList(),
        directory: directory,
      ),
    };
  }
}
