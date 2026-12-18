import "package:entoli_core/model/project.dart" show everyProject;
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../providers.dart";
import "agent_files.dart";
import "own_prompts.dart";

final agentGrantsProvider = Provider(AgentGrants.new);

/// What the user switching a connector on grants the agents: its id, added
/// to every agent's `tools:` list that does not name it. The user expects
/// what they switched on to work, and an agent written before it existed
/// would otherwise never see it.
class AgentGrants {
  AgentGrants(this._ref);

  final Ref _ref;

  Future<void> grantEverywhere(String id) =>
      _everywhere((files) => files.addTool(id));

  /// [id] granted to every agent [renamed] was: the connector it names was
  /// renamed, and an agent that listed it lists it still.
  Future<void> grantRenamed(String renamed, String id) =>
      _everywhere((files) => files.addToolBeside(id, renamed));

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
