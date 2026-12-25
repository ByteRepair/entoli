import "package:flutter/material.dart";

import "../../../model/cards/plan_card.dart";
import "../../../model/plan.dart";
import "../../translation.dart";
import "../activity/card.dart" show handOffOf;
import "../widgets/plan_view.dart";
import "card_frame.dart";
import "card_renderer.dart";

/// The card's plan parsed once, so a rebuild does not read the markdown again.
final _documents = Expando<PlanDocument>("plan card");

class PlanRenderer extends CardRenderer<PlanCard> {
  const PlanRenderer() : super(PlanCard.kindName, PlanCard.from);

  @override
  Widget build(BuildContext context, PlanCard data, String chatId) =>
      PlanCardView(data, chatId: chatId);
}

/// The plan as it was put to the user: every task with whether it was done
/// then, each opening to the plan written for it, and the way to the chat's
/// plan as the file has it now.
class PlanCardView extends StatelessWidget {
  const PlanCardView(this.plan, {super.key, required this.chatId});

  final PlanCard plan;
  final String chatId;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final document = _documents[plan] ??= PlanDocument(plan.plan);
    final (done, total) = document.progress;
    return CardFrame(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const Icon(Icons.checklist),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      plan.title ?? context.tr.transcript.plan,
                      style: theme.textTheme.titleMedium,
                    ),
                    Text(
                      context.tr.transcript.doneOfTotalTasksDone(
                        done: done,
                        total: total,
                      ),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: context.tr.view.openThePlan,
                icon: const Icon(Icons.open_in_full),
                onPressed: () => handOffOf(context).openPlan(chatId),
              ),
            ],
          ),
          PlanTaskList(sections: document.sections),
        ],
      ),
    );
  }
}
