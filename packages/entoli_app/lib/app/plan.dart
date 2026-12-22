import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/plan.dart";

import "devices/chat.dart";

/// Read again when [planRevision] moves rather than watched, since every
/// write to the file lands in the conversation as a result.
final planProvider = FutureProvider.autoDispose
    .family<List<PlanSection>?, String>((ref, chatId) async {
      ref.watch(
        chatViewProvider(
          chatId,
        ).select((view) => planRevision(view.chat?.messages ?? const [])),
      );
      final text = await ref.watch(deviceChatProvider(chatId)).readPlan();
      final sections = planSectionsFrom(text);
      return sections.isEmpty ? null : sections;
    });
