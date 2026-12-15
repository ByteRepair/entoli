import "package:flutter/foundation.dart" show ValueListenable;
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/caption.dart";
import "package:entoli_core/model/chat_meta.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/dialogs.dart";

import "../../core/l10n/translation.dart";
import "../../providers.dart";
import "../../app/devices/chat.dart";
import "../chat/widgets/turn_surface.dart";
import "../settings/settings_category.dart";
import "package:entoli_core/view/widgets/nav_drawer.dart";
import "transcript.dart";
import "../../app/turn_surface.dart";
import "../../app/voice_controller.dart";
import "widgets/transcript_window.dart";
import "widgets/voice_bloom.dart";
import "widgets/voice_controls.dart";

/// Open voice mode over [chatId], or offer the settings that would make it
/// possible. Every way in goes through here — the composer's circle and the
/// assistant gesture's voice view — so there is one answer to what asking for
/// it means with the models not downloaded.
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
  await _push(context, chatId);
}

/// Voice mode with nothing to speak into yet — the new-chat screen's circle,
/// and the assistant gesture's voice view. **Nothing is created here**: the
/// page opens on no chat and `VoiceController` makes one when it hears the
/// first word, which is the same rule the composer keeps. [meta] is the
/// settings that screen offered, spent on the chat whichever way it is
/// started.
Future<void> startVoiceChat(
  BuildContext context,
  WidgetRef ref, {
  ChatMeta? meta,
}) async {
  if (!await _haveModels(context, ref) || !context.mounted) return;
  closeNavDrawer(context);
  await _push(context, null, meta: meta);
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

Future<void> _push(BuildContext context, String? chatId, {ChatMeta? meta}) {
  return Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) => VoicePage(chatId: chatId, meta: meta),
    ),
  );
}

/// Voice mode: an orb for what the microphone hears and five scrolling lines
/// of what has been said, over the chat that was already open. It is a view,
/// not a mode the conversation is in — which is why the turn's own surface and
/// its question panel are the same widgets the chat page draws.
class VoicePage extends ConsumerStatefulWidget {
  const VoicePage({super.key, required this.chatId, this.meta});

  /// The chat to speak into, or null to make one on the first word. It is also
  /// the session's key — see `voiceControllerProvider`.
  final String? chatId;

  /// What that chat will be made with, where there is one to make.
  final ChatMeta? meta;

  @override
  ConsumerState<VoicePage> createState() => _VoicePageState();
}

class _VoicePageState extends ConsumerState<VoicePage> {
  /// The session this page drives. Read per call rather than held: the `build`
  /// below is what keeps it alive, and there is no `dispose` here to reach it
  /// from — leaving is the last watcher going, which disposes the session,
  /// which shuts it.
  VoiceController get _voice =>
      ref.read(voiceControllerProvider(widget.chatId).notifier);

  @override
  void initState() {
    super.initState();
    // After the frame: starting loads two models and opens the microphone, and
    // a permission prompt during the first build is one nobody has a screen to
    // answer over yet.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _voice.start(meta: widget.meta);
    });
  }

  @override
  Widget build(BuildContext context) {
    // The session and nothing else: what the chat is doing changes sixty times
    // a second while a reply streams, and none of it reaches this page.
    final voice = ref.watch(voiceControllerProvider(widget.chatId));

    return Scaffold(
      // Nothing in the actions: the bar's own back arrow already pops this
      // route, and leaving is what going back to typing is.
      appBar: AppBar(title: _Title(chatId: voice.chatId)),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: Center(child: VoiceBloom(state: voice)),
            ),
            if (voice.error != null)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 8,
                ),
                child: Text(
                  voice.error!,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            _Script(chatId: voice.chatId, saying: voice.captions),
            const SizedBox(height: 16),
            // Bottom-most, where the composer is on the page this stands in
            // for: it is what there is to do here.
            VoiceControls(
              state: voice,
              onMute: _voice.togglePaused,
              onTalk: _voice.talk,
              onStop: _voice.hush,
              onDone: () => Navigator.of(context).maybePop(),
            ),
            const SizedBox(height: 16),
          ],
        ),
      ),
    );
  }
}

/// The chat's name, watched on its own so that a streaming reply does not
/// rebuild the bar to draw the title it already had.
class _Title extends ConsumerWidget {
  const _Title({required this.chatId});

  /// The chat being spoken into, which is null until the first word makes one.
  /// Handed down rather than watched here: the bar is rebuilt by the session
  /// this came from, and watching it again would be the same rebuild twice.
  final String? chatId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final title = chatId == null
        ? null
        : ref.watch(
            chatViewProvider(chatId!).select((view) => view.chat?.state.title),
          );
    return Text(
      title == null ? context.tr.chat.voice : title.titled(context.tr),
    );
  }
}

/// What has been said, and whatever the turn has put on screen above the
/// buttons. Its own widget because it is the half that changes with every
/// delta: the orb and the controls answer to the session, which moves a
/// handful of times a turn, and both are expensive to build.
class _Script extends ConsumerStatefulWidget {
  const _Script({required this.chatId, required this.saying});

  /// The chat being spoken into, null until the first word makes one.
  final String? chatId;

  /// See [VoiceViewState.captions].
  final ValueListenable<List<Caption>>? saying;

  @override
  ConsumerState<_Script> createState() => _ScriptState();
}

class _ScriptState extends ConsumerState<_Script> {
  final _transcript = Transcript();

  @override
  Widget build(BuildContext context) {
    final chatId = widget.chatId;
    // Nothing said yet, so nothing has been said back — but the window is drawn
    // at its own height either way, so the orb does not jump up the screen when
    // the first line lands. One shape rather than two, or the empty one is
    // shorter than the state it stands in for by exactly the gap below it.
    final chat = chatId == null ? null : ref.watch(chatViewProvider(chatId));
    final driver = chatId == null
        ? null
        : ref.watch(ref.watch(deviceChatProvider(chatId)).driver);
    final lines = _transcript.of(
      chat?.chat?.messages ?? const <Message>[],
      context.tr,
      switch (chat?.chat) {
        null => const {},
        final chat => Caption.of(chat),
      },
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: switch (widget.saying) {
            null => TranscriptWindow(lines: lines),
            final saying => ValueListenableBuilder(
              valueListenable: saying,
              builder: (context, captions, _) => TranscriptWindow(
                lines: [...lines, ...captions.map(VoiceLine.caption)],
              ),
            ),
          },
        ),
        const SizedBox(height: 12),
        if (chat != null && driver != null) ...[
          TurnSurface(view: chat, notifier: driver),
          if (TurnSurfaceModel(chat).asked != null)
            TurnQuestions(view: chat, notifier: driver),
        ],
      ],
    );
  }
}
