import "package:entoli_core/agent/integrations/device_integrations.dart";
import "package:entoli_core/agent/integrations/integration.dart";
import "package:entoli_core/model/project.dart" show everyProject;
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../providers.dart";
import "../prompts/agent_files.dart";
import "../prompts/own_prompts.dart";

final integrationSwitchesProvider = Provider(IntegrationSwitches.new);

/// Switching the device's integrations, wherever the user does it: on
/// Settings > Integrations, or answering an agent that asked.
class IntegrationSwitches {
  IntegrationSwitches(this._ref);

  final Ref _ref;

  DeviceIntegrations get _device => _ref.read(deviceIntegrationsProvider);

  /// Asks the system first where it has not been asked, switching on every
  /// integration above [integration] that is off, and answers the system's
  /// word and whose it was, for the caller to say what to do about a
  /// refusal. Once on, every agent with a `tools:` list of its own is given
  /// the ids of those it switched on where its list does not name them: the user switching it on
  /// expects it to work, and an agent written before it existed would
  /// otherwise never see it.
  Future<SwitchAnswer> switchOn(Integration integration) async {
    final answer = await _device.switchOn(integration);
    for (final on in answer.switched) {
      await _addToAgents(on.kind.id);
    }
    _ref.invalidate(integrationStatesProvider);
    return answer;
  }

  Future<void> switchOff(Integration integration) async {
    await _device.switchOff(integration);
    _ref.invalidate(integrationStatesProvider);
  }

  Future<void> _addToAgents(String id) async {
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

/// The device's integrations as they stand, read afresh when invalidated:
/// the system's answer can change while the app is away in its settings, so
/// the settings page invalidates it on its return.
final integrationStatesProvider =
    FutureProvider.autoDispose<List<IntegrationState>>(
      (ref) => ref.watch(deviceIntegrationsProvider).states(),
    );
