import "package:entoli_core/model/cephalon/cephalon_driver.dart";
import "package:entoli_core/view/translation.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../app/cephalon/cephalon_seat.dart";
import "../../app/composer.dart"
    show ComposerBinding, ComposerModel, ComposerText, composerTextProvider;
import "../../app/devices/chat.dart";
import "../../app/selection.dart";
import "../../core/l10n/translation.dart";
import "../chat/widgets/composer.dart";
import "../chat/widgets/turn_surface.dart";
import "../widgets/approval_frame.dart";

/// The whole window while Cephalon runs: its status, what it asks the user
/// to approve, and a text-only composer with Listen and Stop beside Send.
/// What is typed goes to Cephalon, which keeps it in the chat.
class CephalonBar extends ConsumerStatefulWidget {
  const CephalonBar({super.key, required this.seated});

  final SeatedCephalon seated;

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
    final SeatedCephalon(:session, :state) = widget.seated;
    final chatId = state.chatId;
    final ComposerBinding binding;
    Widget? surface;
    void tell(String text, List<Object> _) => session.tell(text);
    if (chatId == null) {
      final at = ref.watch(selectedProjectProvider);
      binding = ComposerBinding(
        agentSpeaking: false,
        onSend: tell,
        enabled: state.ready,
        listening: state.listening,
        attachments: false,
        dictation: false,
        commands: false,
        project: at.project,
        device: at.device,
      );
    } else {
      final on = ref.watch(deviceChatProvider(chatId));
      final view = ref.watch(on.view);
      final driver = ref.watch(on.driver);
      binding = ComposerBinding(
        agentSpeaking: false,
        onSend: tell,
        enabled: state.ready,
        listening: state.listening,
        attachments: false,
        dictation: false,
        commands: false,
        project: view.chat?.state.project,
        device: on.runsOn,
      );
      if (driver != null && view.chat != null) {
        surface = TurnSurface(
          view: view,
          notifier: driver,
          onWithdrawn: _composer.restore,
        );
      }
    }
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
                    if (state.request case final request?)
                      CephalonApprovalPanel(
                        request: request,
                        onAnswer: session.answer,
                      ),
                    ?surface,
                  ],
                ),
              ),
            ),
            _StatusLine(state: state),
            Composer(
              model: _composer,
              binding: binding,
              extra: [
                Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: IconButton(
                    onPressed: state.ready ? session.toggleListening : null,
                    isSelected: state.listening,
                    icon: const Icon(Icons.mic_none),
                    selectedIcon: const Icon(Icons.mic),
                    tooltip: state.listening ? tr.chat.mute : tr.chat.listen,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: IconButton.outlined(
                    onPressed: ref.read(cephalonSeatProvider.notifier).close,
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

class _StatusLine extends StatelessWidget {
  const _StatusLine({required this.state});

  final CephalonViewState state;

  @override
  Widget build(BuildContext context) {
    final tr = context.tr.chat;
    final theme = Theme.of(context);
    final words = switch (state.status) {
      CephalonStatus.starting => tr.cephalonStarting,
      CephalonStatus.watching => tr.cephalonWatching,
      CephalonStatus.acting => tr.cephalonActing,
      CephalonStatus.approving => tr.cephalonApproving,
      CephalonStatus.failed => state.error ?? tr.cephalonStopped,
      CephalonStatus.off => tr.cephalonStopped,
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 4, 24, 0),
      child: Text(
        state.listening ? "$words · ${tr.listening}" : words,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.labelMedium?.copyWith(
          color: state.status == CephalonStatus.failed
              ? theme.colorScheme.error
              : theme.colorScheme.onSurfaceVariant,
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
