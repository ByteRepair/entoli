import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/dialogs.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../app/voice/dictation_models.dart";
import "../../app/voice/talk_style.dart" show voiceReadyProvider;
import "../../core/l10n/translation.dart";
import "../settings/settings_category.dart";

/// Whether voice mode has its models, offering the settings that pick them
/// where it does not.
Future<bool> haveVoiceModels(BuildContext context, WidgetRef ref) async =>
    ref.read(voiceReadyProvider) ||
    await _offerSettings(
      context,
      title: context.tr.chat.voiceModeIsNotSetUp,
      message: context.tr.chat.pickHowYouTalkAnd,
    );

/// [haveVoiceModels], for dictation.
Future<bool> haveDictationModel(BuildContext context, WidgetRef ref) async =>
    ref.read(dictationReadyProvider) ||
    await _offerSettings(
      context,
      title: context.tr.chat.dictationIsNotSetUp,
      message: context.tr.chat.pickATranscriptionModel,
    );

/// Never ready, whatever was answered: picking is done on the page it opens.
Future<bool> _offerSettings(
  BuildContext context, {
  required String title,
  required String message,
}) async {
  final go = await confirm(
    context,
    title: title,
    message: message,
    confirmLabel: context.tr.chat.openSettings,
  );
  if (go && context.mounted) {
    await openSettings(context, category: SettingsCategory.voice);
  }
  return false;
}
