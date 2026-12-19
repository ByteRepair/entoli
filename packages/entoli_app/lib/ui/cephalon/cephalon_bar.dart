import "package:entoli_core/model/cephalon/cephalon_driver.dart";
import "package:entoli_core/view/fonts.dart";
import "package:entoli_core/view/translation.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../app/cephalon/cephalon_seat.dart";
import "../../app/chat_session.dart";
import "../../app/composer.dart" show ComposerBinding, ComposerModel;
import "../../app/devices/chat.dart";
import "../../app/new_chat_session.dart";
import "../../app/selection.dart";
import "../../core/l10n/translation.dart";
import "../chat/widgets/composer.dart";
import "../chat/widgets/turn_surface.dart";

/// The whole window while Cephalon runs: its status, what it asks the user
/// to approve, and the chat's own composer, with Listen and Stop beside Send.
/// What is typed goes to Cephalon, which keeps it in the chat.
class CephalonBar extends ConsumerWidget {
  const CephalonBar({super.key, required this.seated});

  final SeatedCephalon seated;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final SeatedCephalon(:session, :state) = seated;
    final chatId = state.chatId;
    final ComposerModel model;
    final ComposerBinding binding;
    Widget? surface;
    void tell(String text, List<Object> _) => session.tell(text);
    if (chatId == null) {
      model = ref.watch(newChatSessionProvider).composer;
      final at = ref.watch(selectedProjectProvider);
      binding = ComposerBinding(
        agentSpeaking: false,
        onSend: tell,
        project: at.project,
        device: at.device,
      );
    } else {
      model = ref.watch(chatSessionProvider(chatId)).composer;
      final on = ref.watch(deviceChatProvider(chatId));
      final view = ref.watch(on.view);
      final driver = ref.watch(on.driver);
      binding = ComposerBinding(
        agentSpeaking: false,
        onSend: tell,
        project: view.chat?.state.project,
        device: on.runsOn,
      );
      if (driver != null && view.chat != null) {
        surface = TurnSurface(
          view: view,
          notifier: driver,
          onWithdrawn: model.restore,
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
              model: model,
              binding: binding,
              listening: state.listening,
              extra: [
                Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: IconButton(
                    onPressed: session.toggleListening,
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
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tr = context.tr;
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        border: Border.all(color: scheme.outlineVariant),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: request.realPointer
                      ? scheme.errorContainer
                      : scheme.primaryContainer,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  request.realPointer ? Icons.back_hand_outlined : Icons.mouse,
                  size: 16,
                  color: request.realPointer
                      ? scheme.onErrorContainer
                      : scheme.onPrimaryContainer,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  tr.chat.cephalonWantsTo,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          if (request.realPointer) ...[
            const SizedBox(height: 8),
            Text(
              tr.chat.cephalonTakesYourPointer,
              style: theme.textTheme.bodyMedium?.copyWith(color: scheme.error),
            ),
          ],
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerLowest,
              border: Border.all(color: scheme.outlineVariant),
              borderRadius: BorderRadius.circular(10),
            ),
            child: SelectableText(
              request.command,
              style: theme.textTheme.bodySmall?.copyWith(
                fontFamily: monoFamily,
                color: scheme.onSurface,
                height: 1.45,
              ),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: 8,
            children: [
              TextButton(
                onPressed: () => onAnswer(false),
                style: TextButton.styleFrom(foregroundColor: scheme.error),
                child: Text(tr.common.deny),
              ),
              FilledButton(
                onPressed: () => onAnswer(true),
                child: Text(tr.common.allow),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
