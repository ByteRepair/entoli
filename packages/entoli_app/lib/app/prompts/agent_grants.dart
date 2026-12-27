import "package:entoli_core/agent/mcp/mcp_server.dart" show McpServerKind;
import "package:entoli_core/model/mcp_server_config.dart";
import "package:entoli_core/model/project.dart" show everyProject;
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../providers.dart";
import "agent_files.dart";
import "own_prompts.dart";

final agentGrantsProvider = Provider(AgentGrants.new);

/// The user expects what they switched on to work, and an agent written
/// before it existed would otherwise never see it.
class AgentGrants {
  AgentGrants(this._ref);

  final Ref _ref;

  Future<void> grantEverywhere(String id) =>
      _everywhere((files) => files.addTool(id));

  /// [server]'s grants as saving it makes them, wherever it was saved: one
  /// switched on reaches every agent, which covers a rename in the same save,
  /// and otherwise a rename carries the grant to the agents that listed it.
  Future<void> grantServer(
    McpServerConfig server, {
    McpServerConfig? was,
  }) async {
    final id = McpServerKind.idOf(server.name);
    if (server.enabled && was?.enabled != true) return grantEverywhere(id);
    if (was != null && was.name != server.name) {
      final renamed = McpServerKind.idOf(was.name);
      return _everywhere((files) => files.addToolBeside(id, renamed));
    }
  }

  Future<void> _everywhere(
    Future<bool> Function(AgentFiles files) grant,
  ) async {
    final config = _ref.read(appConfigProvider);
    final changes = _ref.read(promptChangesProvider);
    final named = await _ref.read(projectListProvider.future);
    for (final project in everyProject(named)) {
      if (await grant(AgentFiles(config, project: project))) {
        await changes.reload(project);
      }
    }
  }
}
