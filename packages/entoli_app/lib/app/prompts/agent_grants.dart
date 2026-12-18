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

  Future<void> grantEverywhere(String id) async {
    final config = _ref.read(appConfigProvider);
    final changes = _ref.read(promptChangesProvider);
    final named = await _ref.read(projectListProvider.future);
    for (final project in everyProject(named)) {
      if (await AgentFiles(config, project: project).addTool(id)) {
        await changes.reload(project);
      }
    }
  }
}
