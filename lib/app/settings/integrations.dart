import "package:entoli_core/agent/integrations/device_integrations.dart";
import "package:entoli_core/agent/integrations/integration.dart";
import "package:entoli_core/model/project.dart" show everyProject;
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../providers.dart";
import "../prompts/agent_files.dart";
import "../prompts/own_prompts.dart";

final integrationStatesProvider =
    AsyncNotifierProvider.autoDispose<
      IntegrationStates,
      List<IntegrationState>
    >(IntegrationStates.new);

/// The rows of Settings > Integrations, read afresh when asked: the system's
/// answer can change while the app is away in its settings, so the page
/// refreshes on its return.
class IntegrationStates extends AsyncNotifier<List<IntegrationState>> {
  @override
  Future<List<IntegrationState>> build() =>
      ref.watch(deviceIntegrationsProvider).states();

  void refresh() => ref.invalidateSelf();

  /// Asks the system first where it has not been asked, and answers its
  /// word, for the page to say what to do about a refusal. Once on, every
  /// agent with a `tools:` list of its own is given the integration's id
  /// where its list does not name it: the user switching it on expects it to
  /// work, and an agent written before it existed would otherwise never see
  /// it.
  Future<IntegrationAccess> switchOn(Integration integration) async {
    final access = await ref
        .read(deviceIntegrationsProvider)
        .switchOn(integration);
    if (access == IntegrationAccess.granted) {
      await _addToAgents(integration.kind.id);
    }
    refresh();
    return access;
  }

  Future<void> _addToAgents(String id) async {
    final config = ref.read(appConfigProvider);
    final changes = ref.read(promptChangesProvider);
    final named = await ref.read(projectListProvider.future);
    for (final project in everyProject(named)) {
      if (await AgentFiles(config, project: project).addTool(id)) {
        await changes.reload(project);
      }
    }
  }

  Future<void> switchOff(Integration integration) async {
    await ref.read(deviceIntegrationsProvider).switchOff(integration);
    refresh();
  }
}
