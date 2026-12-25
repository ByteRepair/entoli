import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../transcript/host.dart";
import "../../model/plan.dart";
import "../translation.dart";
import "../widgets/drawer_route.dart";
import "../widgets/page_bar.dart";
import "widgets/plan_view.dart";

/// Open [chatId]'s plan: a drawer over the chat like its settings, a page when
/// narrow.
Future<void> openPlan(BuildContext context, String chatId) =>
    openDrawer(context, (_) => PlanPage(chatId: chatId));

/// A chat's plan: how far it has got, and every task under its heading
/// with whether it is done, each opening to the plan written for it. It
/// follows the turn, the host reading the file again as it grows.
class PlanPage extends ConsumerWidget {
  const PlanPage({super.key, required this.chatId});

  final String chatId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final host = ref.read(transcriptHostProvider);
    final plan = ref.watch(host.plan(chatId));
    final state = ref.watch(
      host.view(chatId).select((view) => view.chat?.planState),
    );
    final sections = plan.value;
    return Scaffold(
      appBar: PageBar(title: context.tr.transcript.plan),
      body: switch (sections) {
        null when plan.isLoading => const Center(
          child: CircularProgressIndicator(),
        ),
        null => Center(child: Text(context.tr.view.thisChatHasNoPlan)),
        final sections => ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            _Progress(sections, state),
            PlanTaskList(sections: sections),
          ],
        ),
      },
    );
  }
}

class _Progress extends StatelessWidget {
  const _Progress(this.sections, this.state);

  final List<PlanSection> sections;

  /// The plan's lifecycle state, shown where it is not active.
  final PlanState? state;

  @override
  Widget build(BuildContext context) {
    final (done, total) = sectionsProgress(sections);
    final state = this.state;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  context.tr.transcript.doneOfTotalTasksDone(
                    done: done,
                    total: total,
                  ),
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
              if (state != null && !state.isActive)
                Text(
                  planStatusLabel(state.status).said(context.tr),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          LinearProgressIndicator(value: total == 0 ? 0 : done / total),
        ],
      ),
    );
  }
}

/// The app bar's way to the plan, there only while the chat has one.
class PlanButton extends ConsumerWidget {
  const PlanButton({super.key, required this.chatId});

  final String chatId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sections = ref
        .watch(ref.read(transcriptHostProvider).plan(chatId))
        .value;
    if (sections == null) return const SizedBox.shrink();
    final (done, total) = sectionsProgress(sections);
    return IconButton(
      tooltip: context.tr.view.planDoneOfTotalDone(done: done, total: total),
      icon: const Icon(Icons.checklist),
      onPressed: () => openPlan(context, chatId),
    );
  }
}
