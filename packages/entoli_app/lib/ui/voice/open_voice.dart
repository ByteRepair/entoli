import "dart:async";

import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/dialogs.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../app/devices/chat.dart";
import "../../app/devices/project.dart";
import "../../app/voice_controller.dart";
import "../../core/l10n/translation.dart";
import "../../providers.dart";
import "../selection.dart";
import "../settings/settings_category.dart";

/// Open voice mode over [chatId], the chat in the pane, or offer the settings
/// that would make it possible. Every way in goes through here or
/// [startVoiceChat], so there is one answer to what asking for it means with
/// no models picked.
Future<void> openVoice(
  BuildContext context,
  WidgetRef ref,
  String chatId,
) async {
  if (ref.read(chatViewProvider(chatId)).chat?.state.imported ?? false) {
    say(context, context.tr.chat.anImportedChatRunsNothing);
    return;
  }
  if (!await _haveModels(context, ref) || !context.mounted) return;
  _start(context, ref, chatId);
}

/// Voice mode on the new-chat screen: its circle, and the assistant gesture's
/// voice view. **Nothing is created here**: the first word heard makes the
/// chat, which is the same rule the composer keeps.
Future<void> startVoiceChat(BuildContext context, WidgetRef ref) async {
  if (!ref.read(newChatHereProvider)) return;
  if (!await _haveModels(context, ref) || !context.mounted) return;
  openNewChat(context, ref);
  _start(context, ref, null);
}

/// The dock stands on the chat pane, so whatever covers that goes.
void _start(BuildContext context, WidgetRef ref, String? chatId) {
  Navigator.of(context).popUntil((route) => route.isFirst);
  unawaited(ref.read(voiceControllerProvider.notifier).start(chatId));
}

Future<bool> _haveModels(BuildContext context, WidgetRef ref) async {
  if (ref.read(voiceReadyProvider)) return true;
  final go = await confirm(
    context,
    title: context.tr.chat.voiceModeNeedsTwoModels,
    message: context.tr.chat.oneToHearYouAnd,
    confirmLabel: context.tr.chat.openSettings,
  );
  if (go && context.mounted) {
    await openSettings(context);
  }
  return false;
}
