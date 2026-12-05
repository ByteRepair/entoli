import "package:entoli_core/agent/integrations/integration.dart";
import "package:entoli_core/model/log.dart" show logFailure;
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../providers.dart";

/// One row of Settings > Integrations: an integration this device
/// implements, whether the user switched it on here, and what the system
/// says about it now.
class IntegrationRow {
  const IntegrationRow({
    required this.integration,
    required this.switched,
    required this.access,
  });

  final Integration integration;
  final bool switched;
  final IntegrationAccess access;

  /// What a turn would be handed.
  bool get live => switched && access == IntegrationAccess.granted;

  /// Switched on here, and the permission taken back in the system's
  /// settings since.
  bool get revoked => switched && access != IntegrationAccess.granted;
}

final integrationRowsProvider =
    AsyncNotifierProvider.autoDispose<IntegrationRows, List<IntegrationRow>>(
      IntegrationRows.new,
    );

/// The rows, read afresh when asked: the system's answer can change while
/// the app is away in its settings, so the page refreshes on its return.
class IntegrationRows extends AsyncNotifier<List<IntegrationRow>> {
  @override
  Future<List<IntegrationRow>> build() async {
    final device = ref.watch(deviceIntegrationsProvider);
    final switched = await device.switchedOn();
    return [
      for (final integration in device.all)
        IntegrationRow(
          integration: integration,
          switched: switched.contains(integration.kind.id),
          access: await _accessOf(integration),
        ),
    ];
  }

  /// A platform that fails to answer is drawn as not granted, so the row
  /// is still there to switch.
  static Future<IntegrationAccess> _accessOf(Integration integration) async {
    try {
      return await integration.access();
    } catch (e) {
      logFailure(
        "integrations",
        "${integration.kind.id} access check failed",
        e,
      );
      return IntegrationAccess.denied;
    }
  }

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
