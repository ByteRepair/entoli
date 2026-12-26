import "../../model/import/import_data.dart";
import "../../model/import/import_types.dart";

/// Reads a tool's MCP server map — `{name: {command, args, env, url, headers}}`
/// as Claude, T3Code and Antigravity write it, and Codex's
/// `[mcp_servers.*]` tables once parsed — into [data]. Only the *names* of the
/// variables and headers a server reads are kept; their values are secrets and
/// are never read. A remote server's bearer-token variable becomes the
/// Authorization header name, and a local server keeps its environment names.
/// [projectFolder] is set for a project's own file. A server with neither a URL
/// nor a command is skipped.
void addJsonMcpServers(Object? raw, ImportData data, {String? projectFolder}) {
  if (raw is! Map) return;
  for (final entry in raw.entries) {
    if (entry.key is! String) continue;
    final name = entry.key as String;
    final config = entry.value;
    if (config is! Map) continue;
    if (data.mcpServers.any(
      (s) => s.name == name && s.projectFolder == projectFolder,
    )) {
      continue;
    }
    final url = config["url"];
    final command = config["command"];
    final isRemote = url is String && url.trim().isNotEmpty;
    final isLocal = command is String && command.trim().isNotEmpty;
    final bearer = switch (config["bearer_token_env_var"]) {
      final String name when name.trim().isNotEmpty => name,
      _ => null,
    };
    if (isRemote) {
      final headers = {
        ...keysOf(config["headers"]),
        ...keysOf(config["http_headers"]),
        // A bearer token is an Authorization header; a remote server's
        // settings hold header names, and the user enters the value.
        if (bearer != null) "Authorization",
      }.toList();
      data.mcpServers.add(
        ImportedMcpServer(
          name: name,
          url: url.trim(),
          headers: headers,
          projectFolder: projectFolder,
        ),
      );
    } else if (isLocal) {
      final args = config["args"];
      // A remote server has no environment of its own; only a local one keeps
      // the names of the variables it reads.
      final environment = {
        ...keysOf(config["env"]),
        // Codex's list of variables it forwards from its own environment.
        ...stringsOf(config["env_vars"]),
        ?bearer,
      }.toList();
      data.mcpServers.add(
        ImportedMcpServer(
          name: name,
          command: command.trim(),
          arguments: [
            if (args is List)
              for (final arg in args)
                if (arg is String) arg,
          ],
          environment: environment,
          directory: switch (config["cwd"]) {
            final String cwd when cwd.trim().isNotEmpty => cwd.trim(),
            _ => null,
          },
          projectFolder: projectFolder,
        ),
      );
    }
  }
}

/// The keys of a map value, as the variable names they stand for.
List<String> keysOf(Object? map) => [
  if (map is Map)
    for (final key in map.keys)
      if (key is String) key,
];

/// The strings of a list value, as the variable names a tool forwards.
List<String> stringsOf(Object? list) => [
  if (list is List)
    for (final value in list)
      if (value is String) value,
];
