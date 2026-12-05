import "package:entoli_core/agent/integrations/device_integrations.dart";
import "package:entoli_core/agent/integrations/integration.dart";
import "package:entoli_core/agent/integrations/location/location_integration.dart";
import "package:entoli_core/view/widgets/busy.dart";
import "package:entoli_core/view/widgets/dialogs.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../app/settings/integrations.dart";
import "../widgets/section_header.dart";

/// Settings > Integrations: what of this device the agent may reach, one
/// switch each. Switching one on asks the system where it has not been
/// asked; which agents use it is each agent's own, on its page under Agents.
class IntegrationsSettings extends ConsumerStatefulWidget {
  const IntegrationsSettings({super.key});

  @override
  ConsumerState<IntegrationsSettings> createState() =>
      _IntegrationsSettingsState();
}

class _IntegrationsSettingsState extends ConsumerState<IntegrationsSettings> {
  /// A permission given or taken back in the system's settings is read again
  /// when the app comes back from them.
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () => ref.read(integrationStatesProvider.notifier).refresh(),
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rows = ref.watch(integrationStatesProvider).value ?? const [];
    return ListView(
      children: [
        const SectionHeader(
          "Integrations",
          description:
              "What of this device the agent may reach. An agent with no "
              "tool list of its own can use every integration switched on "
              "here; one with its own list needs it switched on in that "
              "list, under Agents. These switches are this device's own: "
              "sync and backups do not carry them.",
        ),
        for (final row in rows) _IntegrationTile(row),
      ],
    );
  }
}

class _IntegrationTile extends ConsumerWidget {
  const _IntegrationTile(this.row);

  final IntegrationState row;

  Integration get _integration => row.integration;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rows = ref.read(integrationStatesProvider.notifier);
    return SwitchListTile(
      secondary: Icon(_iconOf(_integration.kind)),
      title: Text(_integration.kind.label),
      subtitle: Text(
        row.revoked
            ? "Entoli no longer has access, so no agent can use it. "
                  "Allow it in the system's settings, or switch it off here."
            : _integration.description,
      ),
      // The app's own switch, which stays the user's to turn off while the
      // system has taken the permission back.
      value: row.switched,
      onChanged: (on) => guarded(context, () async {
        if (!on) return rows.switchOff(_integration);
        final access = await rows.switchOn(_integration);
        if (context.mounted) await _explain(context, access);
      }),
    );
  }

  /// What to do about a refusal the system will not ask about again.
  Future<void> _explain(BuildContext context, IntegrationAccess access) async {
    final label = _integration.kind.label;
    switch (access) {
      case IntegrationAccess.granted:
      case IntegrationAccess.notAsked:
        return;
      case IntegrationAccess.denied:
        final open = await confirm(
          context,
          title: "$label is off for Entoli",
          message:
              "The system will not ask again. Turn on $label for Entoli in "
              "the system's settings, then switch it on here.",
          confirmLabel: "Open Settings",
        );
        if (open) await _integration.openSystemSettings();
      case IntegrationAccess.restricted:
        await tell(
          context,
          title: "$label is restricted",
          message:
              "This device does not let apps use $label: Screen Time or "
              "the device's management has turned it off.",
        );
    }
  }

  static IconData _iconOf(IntegrationKind kind) => switch (kind) {
    locationKind => Icons.place_outlined,
    _ => Icons.hub_outlined,
  };
}
