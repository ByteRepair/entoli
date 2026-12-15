import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../app/voice_controller.dart";
import "voice_dock.dart";

/// Where a chat is answered: [child], or the dock in its place while voice
/// mode is up in the same chat.
class VoiceSeat extends ConsumerWidget {
  const VoiceSeat({
    super.key,
    required this.chatId,
    required this.child,
    this.asking = false,
  });

  /// Null on the new-chat screen.
  final String? chatId;

  final Widget child;

  /// [child] is a question the turn waits on, which stays, the dock low under
  /// it.
  final bool asking;

  static const _swap = Duration(milliseconds: 200);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final up = ref.watch(voiceUpProvider(chatId));
    return AnimatedSize(
      duration: _swap,
      curve: Curves.easeOut,
      alignment: Alignment.bottomCenter,
      // What grows is whole at once, over the conversation making room for it.
      clipBehavior: Clip.none,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (asking) child,
          AnimatedSwitcher(
            duration: _swap,
            // The new one alone, over a composer that can be back before it
            // has faded, which is one field in two places.
            layoutBuilder: (current, _) => current!,
            child: KeyedSubtree(
              key: ValueKey(up),
              child: up
                  ? VoiceDock(low: asking)
                  : asking
                  ? const SizedBox.shrink()
                  : child,
            ),
          ),
        ],
      ),
    );
  }
}
