import "package:entoli_core/model/cephalon/cephalon_driver.dart";
import "package:entoli_core/model/models.dart" show Draft;
import "package:entoli_core/view/translation.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../app/cephalon/cephalon_dialogue.dart";
import "../../app/composer.dart"
    show
        ComposerBinding,
        ComposerModel,
        ComposerText,
        Intake,
        WordsInput,
        composerTextProvider;
import "../../app/devices/chat.dart";
import "../../app/voice/voice_seat.dart";
import "../../app/voice/voice_state.dart";
import "../../core/l10n/translation.dart";
import "../chat/widgets/composer.dart";
import "../chat/widgets/turn_surface.dart";
import "../widgets/approval_frame.dart";

/// The whole window while Cephalon runs: its status, what it asks the user
/// to approve, and a text-only composer with Listen and Stop beside Send.
/// What is typed goes to Cephalon, which keeps it in the chat.
class CephalonBar extends ConsumerStatefulWidget {
  const CephalonBar({super.key, required this.seated});

  final SeatedVoice seated;

  @override
  ConsumerState<CephalonBar> createState() => _CephalonBarState();
}

class _CephalonBarState extends ConsumerState<CephalonBar> {
  late final ComposerText _text;
  late final ComposerModel _composer;

  @override
  void initState() {
    super.initState();
    _text = ref.read(composerTextProvider)();
    _composer = ComposerModel(_text, pick: (_) async => const []);
  }

  @override
  void dispose() {
    _composer.dispose();
    if (_text case final ChangeNotifier field) field.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final (:session, :state) = widget.seated;
    return switch (session.dialogue) {
      final CephalonDialogue dialogue => ValueListenableBuilder(
        valueListenable: dialogue.request,
        builder: (context, request, _) => _bar(context, dialogue, request),
      ),
      _ => const Scaffold(),
    };
  }

  Widget _bar(
    BuildContext context,
    CephalonDialogue dialogue,
    CephalonRequest? request,
  ) {
    final (:session, :state) = widget.seated;
    final ready = state.status != VoiceStatus.starting;
    final tr = context.tr;
    return Scaffold(
      body: SafeArea(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            Flexible(
              child: SingleChildScrollView(
                reverse: true,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (request != null)
                      CephalonApprovalPanel(
                        request: request,
                        onAnswer: dialogue.answer,
                      ),
                    if (state.chatId case final chatId?)
                      _ChatTurn(
                        chatId: chatId,
                        onWithdrawn: (draft) {
                          if (mounted) _composer.restore(draft);
                        },
                      ),
                  ],
                ),
              ),
            ),
            _StatusLine(state: state, approving: request != null),
            Composer(
              model: _composer,
              binding: ComposerBinding(
                agentSpeaking: false,
                onSend: (text, _) => dialogue.tell(text),
                input: WordsInput(
                  !ready
                      ? Intake.closed
                      : state.paused
                      ? Intake.open
                      : Intake.listening,
                ),
              ),
              extra: [
                Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: IconButton(
                    onPressed: ready ? session.togglePaused : null,
                    isSelected: !state.paused,
                    icon: const Icon(Icons.mic_none),
                    selectedIcon: const Icon(Icons.mic),
                    tooltip: state.paused ? tr.chat.listen : tr.chat.mute,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: IconButton.outlined(
                    onPressed: ref.read(voiceSeatProvider.notifier).close,
                    icon: const Icon(Icons.stop),
                    tooltip: tr.common.stop,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// What the chat's own turn asks the user, where a hand-off runs one. Apart
/// from the bar, since it alone follows the reply as it streams.
class _ChatTurn extends ConsumerWidget {
  const _ChatTurn({required this.chatId, required this.onWithdrawn});

  final String chatId;
  final ValueChanged<Draft> onWithdrawn;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final on = ref.watch(deviceChatProvider(chatId));
    final view = ref.watch(on.view);
    final driver = ref.watch(on.driver);
    if (driver == null || view.chat == null) return const SizedBox.shrink();
    return TurnSurface(view: view, notifier: driver, onWithdrawn: onWithdrawn);
  }
}

class _StatusLine extends StatelessWidget {
  const _StatusLine({required this.state, required this.approving});

  final VoiceViewState state;
  final bool approving;

  @override
  Widget build(BuildContext context) {
    final tr = context.tr.chat;
    final theme = Theme.of(context);
    final words = switch (state.status) {
      _ when approving => tr.cephalonApproving,
      VoiceStatus.starting => tr.cephalonStarting,
      VoiceStatus.listening => tr.cephalonWatching,
      VoiceStatus.thinking || VoiceStatus.speaking => tr.cephalonActing,
      VoiceStatus.failed || VoiceStatus.off => tr.cephalonStopped,
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 4, 24, 0),
      child: Text(
        [words, if (!state.paused) tr.listening, ?state.error].join(" · "),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.labelMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

/// An action waiting on the user, drawn as the chat's approval banner is.
/// One that takes the user's own pointer says so before anything else.
class CephalonApprovalPanel extends StatelessWidget {
  const CephalonApprovalPanel({
    super.key,
    required this.request,
    required this.onAnswer,
  });

  final CephalonRequest request;
  final ValueChanged<bool> onAnswer;

  @override
  Widget build(BuildContext context) {
    final tr = context.tr;
    return ApprovalFrame(
      icon: request.realPointer ? Icons.back_hand_outlined : Icons.mouse,
      title: tr.chat.cephalonWantsTo,
      note: request.realPointer ? tr.chat.cephalonTakesYourPointer : null,
      warns: request.realPointer,
      detail: request.command,
      actions: [
        TextButton(
          onPressed: () => onAnswer(false),
          style: TextButton.styleFrom(
            foregroundColor: Theme.of(context).colorScheme.error,
          ),
          child: Text(tr.common.deny),
        ),
        FilledButton(
          onPressed: () => onAnswer(true),
          child: Text(tr.common.allow),
        ),
      ],
    );
  }
}
