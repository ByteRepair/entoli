import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/plan.dart";

import "devices/chat.dart";

/// Read again when [planRevision] moves, or when a `plan` record moves the
/// state, rather than watched — every write to `PLAN.md` lands in the
/// conversation as a result, and the state is the log's.
final planProvider = FutureProvider.autoDispose
    .family<List<PlanSection>?, String>((ref, chatId) async {
      ref.watch(
        chatViewProvider(chatId).select(
          (view) => (
            planRevision(view.chat?.messages ?? const []),
            view.chat?.planState,
          ),
        ),
      );
      final text = await ref.watch(deviceChatProvider(chatId)).readPlan();
      final sections = planSectionsFrom(text);
      return sections.isEmpty ? null : sections;
    });
