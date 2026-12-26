import "package:collection/collection.dart";
import "package:uuid/uuid.dart";

/// An MCP server the user added. What it is reached with that is a secret — a
/// header's value, a variable's — is in the secret store under [id], never
/// here.
sealed class McpServerConfig {
  const McpServerConfig({
    required this.id,
    required this.name,
    this.enabled = true,
    this.note,
    this.protocolVersion,
  });

  /// The config in [json], or null where it is not one this build reads.
  static McpServerConfig? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json["id"], name = json["name"];
    if (id is! String || name is! String || !isMcpServerName(name)) return null;
    final enabled = json["enabled"] != false;
    final note = json["note"] is String ? json["note"] as String : null;
    final protocolVersion = json["protocolVersion"] is String
        ? json["protocolVersion"] as String
        : null;
    List<String> strings(Object? list) => [
      if (list is List)
        for (final item in list)
          if (item is String) item,
    ];
    return switch (json["type"]) {
      "http" when json["url"] is String => RemoteMcpServer(
        id: id,
        name: name,
        enabled: enabled,
        note: note,
        protocolVersion: protocolVersion,
        url: Uri.parse(json["url"] as String),
        headers: strings(json["headers"]),
        clientId: json["clientId"] is String
            ? json["clientId"] as String
            : null,
      ),
      "stdio" when json["command"] is String => LocalMcpServer(
        id: id,
        name: name,
        enabled: enabled,
        note: note,
        protocolVersion: protocolVersion,
        command: json["command"] as String,
        arguments: strings(json["args"]),
        variables: strings(json["env"]),
        directory: json["cwd"] is String ? json["cwd"] as String : null,
      ),
      _ => null,
    };
  }

  /// Stable across renames: what its secrets and its sign-in are kept under.
  final String id;

  /// What the agent knows it by: its grant `mcp:<name>`, its skill
  /// `mcp-<name>` and its tools' prefix. Unique where it is configured.
  final String name;
  final bool enabled;

  /// What the user says it is for, which the model reads beside its skill.
  final String? note;

  /// The protocol version the user says it speaks, or null to find out.
  final String? protocolVersion;

  List<String> get secretNames;

  String secretKeyOf(String name);

  String get secretPrefix => "$id.";

  McpServerConfig withEnabled(bool enabled) =>
      McpServerConfig.fromJson({...toJson(), "enabled": enabled})!;

  Map<String, Object?> toJson();

  /// Where it is: a remote server's host, a local one's command.
  String get where;

  /// Whether this and [other] reach the same server, apart from their id, name
  /// and the fields the user owns locally (enabled, note, protocolVersion).
  bool sameEndpoint(McpServerConfig other) => switch ((this, other)) {
    (RemoteMcpServer a, RemoteMcpServer b) =>
      a.url == b.url &&
          const UnorderedIterableEquality().equals(a.headers, b.headers) &&
          a.clientId == b.clientId,
    (LocalMcpServer a, LocalMcpServer b) =>
      a.command == b.command &&
          const DeepCollectionEquality().equals(a.arguments, b.arguments) &&
          const UnorderedIterableEquality().equals(a.variables, b.variables) &&
          a.directory == b.directory,
    _ => false,
  };

  @override
  bool operator ==(Object other) =>
      other is McpServerConfig &&
      const DeepCollectionEquality().equals(toJson(), other.toJson());

  @override
  int get hashCode => const DeepCollectionEquality().hash(toJson());

  Map<String, Object?> get _common => {
    "id": id,
    "name": name,
    if (!enabled) "enabled": false,
    "note": ?note,
    "protocolVersion": ?protocolVersion,
  };

  static String newId() => const Uuid().v4();
}

class RemoteMcpServer extends McpServerConfig {
  const RemoteMcpServer({
    required super.id,
    required super.name,
    required this.url,
    super.enabled,
    super.note,
    super.protocolVersion,
    this.headers = const [],
    this.clientId,
  });

  final Uri url;

  /// The headers sent with every request, by name; their values are secrets.
  final List<String> headers;

  /// A client the user registered with the server's sign-in themselves, for
  /// a server that neither takes Entoli's document nor registers it.
  final String? clientId;

  @override
  List<String> get secretNames => headers;

  @override
  String secretKeyOf(String name) => "$id.header.$name";

  String get clientSecretKey => "$id.client-secret";

  @override
  String get where => url.host;

  @override
  Map<String, Object?> toJson() => {
    ..._common,
    "type": "http",
    "url": "$url",
    if (headers.isNotEmpty) "headers": headers,
    "clientId": ?clientId,
  };
}

/// A program on this device, spoken to over its standard input and output.
class LocalMcpServer extends McpServerConfig {
  const LocalMcpServer({
    required super.id,
    required super.name,
    required this.command,
    super.enabled,
    super.note,
    super.protocolVersion,
    this.arguments = const [],
    this.variables = const [],
    this.directory,
  });

  final String command;
  final List<String> arguments;

  /// The environment variables it is started with, by name; their values
  /// are secrets.
  final List<String> variables;

  /// Where it starts; null for the user's home.
  final String? directory;

  @override
  List<String> get secretNames => variables;

  @override
  String secretKeyOf(String name) => "$id.env.$name";

  @override
  String get where => command;

  @override
  Map<String, Object?> toJson() => {
    ..._common,
    "type": "stdio",
    "command": command,
    if (arguments.isNotEmpty) "args": arguments,
    if (variables.isNotEmpty) "env": variables,
    "cwd": ?directory,
  };
}

/// Lowercase letters, digits and dashes, starting with a letter: safe in a
/// grant, a skill and a tool name alike, and short enough that its tools' names
/// fit a provider's 64 characters.
bool isMcpServerName(String name) =>
    RegExp(r"^[a-z][a-z0-9-]{0,23}$").hasMatch(name);

bool isMcpServerUrl(String url) {
  final parsed = Uri.tryParse(url.trim());
  return parsed != null &&
      const {"http", "https"}.contains(parsed.scheme) &&
      parsed.host.isNotEmpty;
}

/// The servers configured at one level, read leniently: one this build cannot
/// read is left out rather than failing the rest.
List<McpServerConfig> mcpServersFrom(Object? json) => [
  if (json is List)
    for (final item in json) ?McpServerConfig.fromJson(item),
];

/// Where [server]'s sign-in is kept among the MCP secrets, this device's alone:
/// a backup or a peer gets every other secret of a server, and each device
/// signs in itself.
String mcpSignInKey(String server) => "$server.oauth";

bool isMcpSignInKey(String key) => key.endsWith(".oauth");
