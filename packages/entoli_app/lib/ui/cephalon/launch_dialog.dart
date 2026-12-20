import "package:entoli_core/model/cephalon/desktop_host.dart"
    show DesktopPermissions;
import "package:entoli_core/model/chat_meta.dart";
import "package:entoli_core/view/translation.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../app/cephalon/drive_style.dart";
import "../../app/voice/voice_seat.dart";
import "../../providers.dart" show appSettingsProvider;
import "../../core/l10n/translation.dart";
import "../settings/settings_category.dart";

/// Cephalon over [chatId], or over the new-chat screen for null, whose chat
/// is made with [meta] on the first words. Settings > Cephalon instead where
/// it has no model or the system has not granted it the desktop; otherwise
/// asked first, since it hands the model the whole device.
Future<void> openCephalon(
  BuildContext context,
  WidgetRef ref,
  String? chatId, {
  ChatMeta? meta,
}) async {
  // The system's answer may not be in yet on the first press.
  await ref
      .read(cephalonPermissionsProvider.future)
      .catchError((_) => const DesktopPermissions(screen: false, input: false));
  if (!context.mounted) return;
  if (!ref.read(cephalonReadyProvider)) {
    return openSettings(context, category: SettingsCategory.cephalon);
  }
  if (!await confirmLaunch(context) || !context.mounted) return;
  final style = DriveStyle.of(ref.read(appSettingsProvider).cephalonStyle);
  await ref
      .read(voiceSeatProvider.notifier)
      .open(chatId, meta: meta, style: style);
}

/// The question Cephalon is launched past, true for Launch.
Future<bool> confirmLaunch(BuildContext context) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => const LaunchDialog(),
    ) ??
    false;

class LaunchDialog extends StatelessWidget {
  const LaunchDialog({super.key});

  @override
  Widget build(BuildContext context) {
    final tr = context.tr;
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text(tr.chat.launchCephalon),
      content: Text.rich(
        TextSpan(
          children: [
            TextSpan(text: tr.chat.cephalonLaunchQuestion),
            const TextSpan(text: " "),
            TextSpan(
              text: tr.chat.cephalonLaunchWarning,
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(tr.common.cancel),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(tr.chat.launch),
        ),
      ],
    );
  }
}
