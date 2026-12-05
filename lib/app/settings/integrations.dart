import "package:entoli_core/agent/integrations/device_integrations.dart";
import "package:entoli_core/agent/integrations/integration.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../providers.dart";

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
  /// word, for the page to say what to do about a refusal.
  Future<IntegrationAccess> switchOn(Integration integration) async {
    final access = await ref
        .read(deviceIntegrationsProvider)
        .switchOn(integration);
    refresh();
    return access;
  }

  Future<void> switchOff(Integration integration) async {
    await ref.read(deviceIntegrationsProvider).switchOff(integration);
    refresh();
  }
}
