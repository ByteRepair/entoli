import "dart:async";

import "package:entoli_core/model/cephalon/cephalon_style.dart";
import "package:entoli_core/model/cephalon/desktop_host.dart";
import "package:entoli_core/model/permission.dart" show ApproveMode;
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/transcript/reader.dart" show SettingReader;
import "package:entoli_core/view/translation.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../app/cephalon/drive_style.dart";
import "../../app/settings/scope.dart";
import "../../core/l10n/translation.dart";
import "../../providers.dart";
import "../widgets/section_header.dart";
import "approve_mode_field.dart";
import "llm_settings.dart" show ClassifierChoice;
import "scoped.dart";
import "settings_category.dart";
import "settings_part_page.dart";

const _app = AppAddress();

/// Settings > Cephalon: how it sees the desktop and with which model, how
/// its actions are approved, and what the system has granted it. Not drawn
/// where the device cannot be driven.
class CephalonSettings extends SettingsCategoryPage {
  const CephalonSettings({super.key});

  @override
  SettingsCategory get category => SettingsCategory.cephalon;

  @override
  bool supported(SettingReader reader) =>
      reader.watch(cephalonAvailableProvider);

  @override
  List<SettingsSection> get sections => const [
    SettingsSection("cephalon.sees", _SeesSection()),
    SettingsSection("cephalon.approvals", _ApprovalsSection()),
    SettingsSection("cephalon.permissions", _PermissionsSection()),
  ];
}

class _SeesSection extends ConsumerWidget {
  const _SeesSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tr = context.tr;
    final style = DriveStyle.of(
      ref.watch(appSettingsProvider.select((s) => s.cephalonStyle)),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(
          tr.settings.howCephalonSees,
          description: tr.settings.pickHowCephalonSees,
        ),
        ScopedRadios(
          setting: SettingKeys.cephalonStyle,
          at: _app,
          title: tr.settings.howCephalonSees,
          options: {
            for (final style in CephalonStyle.values)
              style: (
                name: DriveStyle.of(style).name(tr),
                about: DriveStyle.of(style).about(tr),
              ),
          },
        ),
        for (final slot in style.slots)
          ScopedModel(
            keys: slot.keys,
            at: _app,
            title: tr.settings.drivesTheDesktop,
            offLabel: tr.common.none,
            description: tr.settings.nothingToDriveWith,
          ),
      ],
    );
  }
}

class _ApprovalsSection extends StatelessWidget {
  const _ApprovalsSection();

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SectionHeader(context.tr.settings.cephalonApprovals),
      ApproveModeField(
        setting: SettingKeys.cephalonApproveMode,
        at: _app,
        title: context.tr.settings.eachAction,
        options: {
          ApproveMode.ask: context.tr.settings.askEveryTime,
          ApproveMode.auto: context.tr.settings.letTheClassifierDecide,
          ApproveMode.never: context.tr.settings.dontAsk,
        },
        description: context.tr.settings.cephalonApprovalsAbout,
        aboutAuto: context.tr.settings.cephalonClassifierAbout,
        aboutNoClassifier: context.tr.settings.cephalonNoClassifier,
      ),
      ClassifierChoice(
        description: context.tr.settings.cephalonClassifierLlmAbout,
      ),
    ],
  );
}

/// What the system has granted.
class _PermissionsSection extends ConsumerStatefulWidget {
  const _PermissionsSection();

  @override
  ConsumerState<_PermissionsSection> createState() =>
      _PermissionsSectionState();
}

class _PermissionsSectionState extends ConsumerState<_PermissionsSection> {
  /// The system says nothing when the user grants one in its own settings,
  /// which may be open beside this page.
  late final Timer _recheck = Timer.periodic(const Duration(seconds: 1), (_) {
    final granted = ref.read(cephalonPermissionsProvider).value;
    if (!(granted?.all ?? false)) ref.invalidate(cephalonPermissionsProvider);
  });

  @override
  void initState() {
    super.initState();
    _recheck;
  }

  @override
  void dispose() {
    _recheck.cancel();
    super.dispose();
  }

  Future<void> _grant(DesktopPermission permission) async {
    await ref.read(cephalonProvider)?.host.request(permission);
    if (mounted) ref.invalidate(cephalonPermissionsProvider);
  }

  @override
  Widget build(BuildContext context) {
    final tr = context.tr.settings;
    final granted = ref.watch(cephalonPermissionsProvider).value;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(
          tr.systemPermissions,
          description: tr.systemPermissionsAbout,
        ),
        for (final (permission, title, about) in [
          (
            DesktopPermission.screen,
            tr.screenRecording,
            tr.screenRecordingAbout,
          ),
          (
            DesktopPermission.input,
            tr.accessibilityInput,
            tr.accessibilityInputAbout,
          ),
        ])
          ListTile(
            key: ValueKey(permission),
            title: Text(title),
            subtitle: Text(about),
            trailing: granted?.has(permission) ?? false
                ? Chip(
                    avatar: const Icon(Icons.check, size: 16),
                    label: Text(tr.granted),
                  )
                : OutlinedButton(
                    onPressed: granted == null
                        ? null
                        : () => _grant(permission),
                    child: Text(tr.grant),
                  ),
          ),
      ],
    );
  }
}
