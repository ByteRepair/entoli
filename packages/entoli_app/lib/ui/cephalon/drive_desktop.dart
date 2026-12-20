import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/dialogs.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../app/cephalon/cephalon.dart";
import "../../core/l10n/translation.dart";
import "../settings/settings_category.dart";

/// Cephalon on, or off where it is on; where it cannot start, why, with the
/// settings that would let it.
Future<void> driveDesktop(BuildContext context, WidgetRef ref) async {
  final started = await ref.read(cephalonProvider.notifier).toggle();
  if (!context.mounted) return;
  final tr = context.tr.chat;
  switch (started) {
    case CephalonStart.started:
      break;
    case CephalonStart.unavailable:
      say(context, context.tr.shell.thisDeviceCannotBeDriven);
    case CephalonStart.needsPermission:
      say(context, tr.grantScreenRecordingAndAccessibility);
    case CephalonStart.needsModels:
      final go = await confirm(
        context,
        title: tr.cephalonIsNotSetUp,
        message: tr.pickHowCephalonSees,
        confirmLabel: tr.openSettings,
      );
      if (go && context.mounted) {
        await openSettings(context, category: SettingsCategory.voice);
      }
  }
}
