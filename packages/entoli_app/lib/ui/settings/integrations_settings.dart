import "package:entoli_core/agent/integrations/calendar/calendar_integration.dart";
import "package:entoli_core/agent/integrations/calendar/tasks_integration.dart";
import "package:entoli_core/agent/integrations/clock/clock_integration.dart";
import "package:entoli_core/agent/integrations/device_integrations.dart";
import "package:entoli_core/agent/integrations/email/email_integration.dart";
import "package:entoli_core/agent/integrations/files/external_files_integration.dart";
import "package:entoli_core/agent/integrations/integration.dart";
import "package:entoli_core/agent/integrations/location/location_integration.dart";
import "package:entoli_core/agent/integrations/messages/message_history_integration.dart";
import "package:entoli_core/agent/integrations/messages/messages_integration.dart";
import "package:entoli_core/agent/integrations/music/music_integration.dart";
import "package:entoli_core/transcript/reader.dart" show SettingReader;
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/busy.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../app/settings/integrations.dart";
import "../../core/l10n/translation.dart";
import "../../providers.dart" show deviceIntegrationsProvider;
import "../integrations/integration_dialogs.dart";
import "../integrations/integration_settings_dialog.dart";
import "../widgets/section_header.dart";
import "settings_category.dart";
import "settings_part_page.dart";

/// Settings > Integrations: what of this device the agent may reach, one
/// switch each. Switching one on asks the system where it has not been
/// asked; which agents use it is each agent's own, on its page under Agents.
class IntegrationsSettings extends SettingsCategoryPage {
  const IntegrationsSettings({super.key});

  @override
  SettingsCategory get category => SettingsCategory.integrations;

  @override
  List<SettingsSection> get sections => const [
    SettingsSection("integrations.integrations", _IntegrationsSection()),
  ];

  /// Only where this device has an integration to offer.
  @override
  bool supported(SettingReader reader) =>
      reader.watch(deviceIntegrationsProvider).all.isNotEmpty;
}

class _IntegrationsSection extends ConsumerStatefulWidget {
  const _IntegrationsSection();

  @override
  ConsumerState<_IntegrationsSection> createState() =>
      _IntegrationsSectionState();
}

class _IntegrationsSectionState extends ConsumerState<_IntegrationsSection> {
  /// A permission given or taken back in the system's settings is read again
  /// when the app comes back from them.
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () => ref.invalidate(integrationStatesProvider),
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(
          context.tr.catalog.integrations,
          description: context.tr.devices.whatOfThisDeviceThe,
        ),
        for (final state in rows) _IntegrationTile(state),
      ],
    );
  }
}

/// One integration's switch; a sub-integration's sits indented under its
/// parent's, and cannot be switched on while the parent is not live.
class _IntegrationTile extends ConsumerWidget {
  const _IntegrationTile(this.row);

  final IntegrationState row;

  Integration get _integration => row.integration;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tr = context.tr;
    final switches = ref.read(integrationSwitchesProvider);
    final parent = row.parent;
    final idle = parent != null && !parent.live;
    return ListTile(
      contentPadding: EdgeInsetsDirectional.only(
        start: 16.0 + 40 * (_integration.kind.lineage.length - 1),
        end: 24,
      ),
      leading: Icon(_iconOf(_integration.kind)),
      title: Text(_integration.kind.label.said(tr)),
      subtitle: Text(
        idle
            ? tr.devices.descriptionWorksOnceParentIs(
                description: _integration.description.said(tr),
                parent: parent.integration.kind.label.said(tr),
              )
            : row.access == IntegrationAccess.unset
            ? tr.devices.descriptionFillInItsSettings(
                description: _integration.description.said(tr),
              )
            : row.revoked
            ? tr.devices.entoliNoLongerHasAccess
            : _integration.description.said(tr),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_integration.fields.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.edit_outlined),
              tooltip: tr.devices.integrationSettings(
                integration: _integration.kind.label.said(tr),
              ),
              onPressed: () => guarded(
                context,
                () => editIntegrationSettings(context, _integration),
              ),
            ),
          // The app's own switch, which stays the user's to turn off while
          // the system has taken the permission back.
          Switch(
            value: row.switched,
            onChanged: idle && !row.switched
                ? null
                : (on) => guarded(context, () async {
                    if (!on) return switches.switchOff(_integration);
                    final answer = await switchOnWithSetup(
                      context,
                      _integration,
                    );
                    if (context.mounted) await explainRefusal(context, answer);
                  }),
          ),
        ],
      ),
    );
  }

  static final _icons = {
    locationKind: Icons.place_outlined,
    calendarKind: Icons.calendar_month_outlined,
    tasksKind: Icons.checklist_outlined,
    clockKind: Icons.alarm_outlined,
    musicKind: Icons.music_note_outlined,
    emailKind: Icons.mail_outline,
    messagesKind: Icons.chat_bubble_outline,
    messageHistoryKind: Icons.history,
    externalFilesKind: Icons.folder_shared_outlined,
  };

  static IconData _iconOf(IntegrationKind kind) =>
      _icons[kind] ?? Icons.hub_outlined;
}
