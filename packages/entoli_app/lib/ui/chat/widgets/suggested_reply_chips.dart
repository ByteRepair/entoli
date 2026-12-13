import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/room/room_state.dart";

import "../../../app/suggested_replies.dart";
import "../../widgets/chip_row.dart";

/// What the user might say next, above the composer. A tap puts it in the
/// composer rather than sending it: the next turn may run commands, so what
/// goes is still the user's to read.
class SuggestedReplyChips extends ConsumerWidget {
  const SuggestedReplyChips({
    super.key,
    required this.chatId,
    required this.view,
    required this.onPicked,
  });

  final String chatId;
  final ChatViewState view;
  final void Function(String reply) onPicked;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final replies =
        ref.watch(suggestedRepliesProvider(chatId))?.shownIn(view) ??
        const <String>[];
    return AnimatedPadding(
      duration: const Duration(milliseconds: 200),
      padding: EdgeInsets.fromLTRB(16, 0, 16, replies.isEmpty ? 0 : 8),
      child: ChipRow(
        entries: [
          for (final reply in replies)
            ChipRowEntry(
              key: ValueKey(reply),
              child: ActionChip(
                label: Text(reply),
                onPressed: () => onPicked(reply),
              ),
            ),
        ],
      ),
    );
  }
}
