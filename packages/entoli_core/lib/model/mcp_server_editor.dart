import "mcp_server_config.dart";

/// Where a server is configured: the app's, which every project gets, or
/// one project's own.
enum McpLevel {
  app,
  project;

  static McpLevel? named(String? name) =>
      values.where((level) => level.name == name).firstOrNull;
}

/// One server as a chat's project has it.
typedef McpServerEntry = ({McpServerConfig server, McpLevel level, bool on});

/// What connecting to a server came to.
sealed class McpReach {
  const McpReach();
}

class McpReached extends McpReach {
  const McpReached(this.tools);

  /// How many tools it lists.
  final int tools;
}

class McpWantsSignIn extends McpReach {
  const McpWantsSignIn();
}

class McpUnreached extends McpReach {
  const McpUnreached(this.reason);

  final String reason;
}

/// The MCP servers as an agent may change them, at the user's asking: the
/// app binds it where the app's settings are. No secret's value passes
/// through it; those are the user's to type into the setup card.
abstract interface class McpServerEditor {
  /// Whether this device starts local servers.
  bool get runsLocal;

  /// Whether [level] holds no server named [name].
  bool nameFree(String name, McpLevel level, String? project);

  /// The servers a chat in [project] has, the app's first.
  List<McpServerEntry> serversOf(String? project);

  /// Adds [server] at [level], [project]'s where that is a project's, and
  /// grants it to every agent.
  Future<void> add(McpServerConfig server, McpLevel level, String? project);

  /// Removes [server] from [level], with everything kept for it.
  Future<void> remove(McpServerConfig server, McpLevel level, String? project);

  /// The names of [server]'s secrets that hold no value yet.
  List<String> unset(McpServerConfig server);

  /// Connects to [server], to say whether it answers.
  Future<McpReach> reach(McpServerConfig server);
}
