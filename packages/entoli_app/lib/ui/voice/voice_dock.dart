import "package:entoli_core/model/chat_meta.dart";
import "package:entoli_core/view/edition.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/dialogs.dart";
import "package:entoli_core/view/widgets/nav_drawer.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../app/devices/chat.dart";
import "../../app/voice/voice_seat.dart";
import "../../app/voice_controller.dart";
import "../../core/l10n/translation.dart";
import "../../providers.dart";
import "../selection.dart";
import "../settings/settings_category.dart";
import "voice_look.dart";
import "widgets/voice_controls.dart";
import "widgets/voiceprint.dart";

/// Open voice mode over [chatId], or offer the settings that would make it
/// possible. Every way in goes through here or [startVoiceChat], so there is
/// one answer to what asking for it means with no models picked.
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
  ref.read(voiceSeatProvider.notifier).open(chatId);
}

/// Voice mode with nothing to speak into yet: the new-chat screen's circle,
/// and the assistant gesture's voice view. **Nothing is created here**: the
/// session makes the chat when it hears the first words, which is the rule
/// the composer keeps. [meta] is the settings that screen offered.
Future<void> startVoiceChat(
  BuildContext context,
  WidgetRef ref, {
  ChatMeta? meta,
}) async {
  if (!await _haveModels(context, ref) || !context.mounted) return;
  closeNavDrawer(context);
  ref.read(selectedChatIdProvider.notifier).select(null);
  ref.read(voiceSeatProvider.notifier).open(null, meta: meta);
}

Future<bool> _haveModels(BuildContext context, WidgetRef ref) async =>
    ref.read(voiceReadyProvider) ||
    await _offerVoiceSettings(
      context,
      title: context.tr.chat.voiceModeIsNotSetUp,
      message: context.tr.chat.pickHowYouTalkAnd,
    );

/// Whether there is a model to dictate with, offering the settings that pick
/// one where there is not.
Future<bool> haveDictationModel(BuildContext context, WidgetRef ref) async =>
    ref.read(pickedRecognitionProvider) != null ||
    await _offerVoiceSettings(
      context,
      title: context.tr.chat.dictationIsNotSetUp,
      message: context.tr.chat.pickATranscriptionModel,
    );

/// Always false: what was asked for still has nothing to run on.
Future<bool> _offerVoiceSettings(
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

/// Voice mode, in the composer's place: the conversation stays the page's, as
/// it is written, and this is what there is to see and do of the session
/// speaking into it. Drawn by whichever page holds the conversation the
/// [VoiceSeat] is over; it starts and ends nothing itself but Done.
class VoiceDock extends ConsumerWidget {
  const VoiceDock({super.key, required this.sessionKey, this.compact = false});

  /// The seat's key, which the session was opened under.
  final String? sessionKey;

  /// Under something taller than a composer, which the voiceprint gives its
  /// room to.
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final voice = ref.watch(voiceControllerProvider(sessionKey));
    final session = ref.read(voiceControllerProvider(sessionKey).notifier);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: Edition.of(context).desk,
        border: Border(top: BorderSide(color: scheme.outlineVariant)),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      ),
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 16),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Voiceprint(state: voice, size: compact ? 56 : 132),
            const SizedBox(height: 12),
            Text(
              voice.error ?? voice.word.said(context.tr),
              textAlign: TextAlign.center,
              style: theme.textTheme.labelLarge?.copyWith(
                color: voice.error == null
                    ? scheme.onSurfaceVariant
                    : scheme.error,
              ),
            ),
            const SizedBox(height: 16),
            VoiceControls(
              state: voice,
              onMute: session.togglePaused,
              onTalk: session.talk,
              onStop: session.hush,
              onDone: ref.read(voiceSeatProvider.notifier).close,
            ),
          ],
        ),
      ),
    );
  }
}
