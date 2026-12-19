import "package:entoli_core/model/cephalon/cephalon_style.dart";
import "package:entoli_core/model/cephalon/cephalon_window.dart";
import "package:entoli_core/model/cephalon/desktop_host.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/transcript/reader.dart" show SettingReader;
import "package:entoli_core/transcript/translation.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/busy.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../app/cephalon/cephalon_errors.dart";
import "../../app/cephalon/cephalon_seat.dart";
import "../../app/cephalon/drive_style.dart";
import "../../app/settings/scope.dart";
import "../../core/l10n/translation.dart";
import "../../providers.dart";
import "../cephalon/shortcut_label.dart";
import "../widgets/prompted_row.dart";
import "../widgets/section_header.dart";
import "llm_settings.dart" show ApproveModeField;
import "scoped.dart";
import "settings_category.dart";
import "settings_part_page.dart";

const _app = AppAddress();

/// Settings > Cephalon: how it sees the desktop and with which model, how
/// its actions are approved, what the system has granted it, and the
/// shortcut to its bar. Not drawn where the device cannot be driven.
class CephalonSettings extends SettingsCategoryPage {
  const CephalonSettings({super.key});

  @override
  SettingsCategory get category => SettingsCategory.cephalon;

  @override
  bool supported(SettingReader reader) =>
      reader.watch(cephalonProvider).host.available;

  @override
  List<SettingsSection> get sections => const [
    SettingsSection("cephalon.sees", _SeesSection()),
    SettingsSection("cephalon.approvals", _ApprovalsSection()),
    SettingsSection("cephalon.permissions", _PermissionsSection()),
    SettingsSection("cephalon.shortcut", _ShortcutSection()),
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
        description: context.tr.settings.cephalonApprovalsAbout,
      ),
    ],
  );
}

/// What the system has granted, asked again whenever the app comes back to
/// the front: the user grants it in the system's settings.
class _PermissionsSection extends ConsumerStatefulWidget {
  const _PermissionsSection();

  @override
  ConsumerState<_PermissionsSection> createState() =>
      _PermissionsSectionState();
}

class _PermissionsSectionState extends ConsumerState<_PermissionsSection> {
  late final AppLifecycleListener _lifecycle = AppLifecycleListener(
    onResume: _refresh,
  );

  @override
  void initState() {
    super.initState();
    _lifecycle;
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  void _refresh() {
    if (mounted) ref.invalidate(cephalonPermissionsProvider);
  }

  Future<void> _grant(DesktopPermission permission) async {
    await ref.read(cephalonProvider).host.request(permission);
    _refresh();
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

/// The shortcut to the bar, tried with the system as it is saved so one
/// another app holds is said here rather than when Cephalon starts.
class _ShortcutSection extends ConsumerStatefulWidget {
  const _ShortcutSection();

  @override
  ConsumerState<_ShortcutSection> createState() => _ShortcutSectionState();
}

class _ShortcutSectionState extends ConsumerState<_ShortcutSection> {
  String? _error;

  Future<void> _save(String? shortcut) async {
    final scope = scopeOf(ref, _app);
    final hotkey = ref.read(cephalonProvider).hotkey;
    final running = ref.read(cephalonSeatProvider)?.state.isOn ?? false;
    final tried = shortcut ?? hotkey?.fallback;
    String? error;
    if (hotkey != null && tried != null) {
      try {
        await hotkey.register(tried);
        // A session running keeps it; otherwise it was only a try.
        if (!running) await hotkey.unregister();
      } catch (e) {
        error = cephalonFailure(e)?.said(ref.read(translationProvider));
        // A refused try may have let go of the session's own.
        if (running) await _restore(hotkey);
      }
    }
    if (mounted) setState(() => _error = error);
    if (error == null) await scope.write(SettingKeys.cephalonHotkey, shortcut);
  }

  Future<void> _restore(CephalonHotkey hotkey) async {
    final saved =
        ref.read(appSettingsProvider).cephalonHotkey ?? hotkey.fallback;
    try {
      await hotkey.register(saved);
    } catch (e) {
      logFailure("cephalon", "the shortcut $saved was not taken back", e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tr = context.tr.settings;
    final scope = scopeOf(ref, _app);
    final shortcut = cephalonShortcut(ref);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(tr.shortcut, description: tr.focusesTheBar),
        PromptedRow(
          label: tr.shortcut,
          shown: shortcutLabel(shortcut),
          subtitle: _error,
          initial: shortcut,
          hint: tr.shortcutHint,
          reset: scope.resetOf(
            SettingKeys.cephalonHotkey,
            title: tr.shortcut,
            write: (value) => guarded(context, () => _save(value)),
            describe: shortcutLabel,
          ),
          onSaved: (text) {
            final picked = text.trim().toLowerCase();
            return _save(picked.isEmpty ? null : picked);
          },
        ),
      ],
    );
  }
}
