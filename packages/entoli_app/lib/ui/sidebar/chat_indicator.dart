import "package:entoli_core/view/edition.dart";
import "package:flutter/material.dart";

import "../../app/sidebar/sidebar_chat.dart";

/// The leading slot of a chat's row: what the chat is doing, or that it has
/// finished since it was last opened. Every fact it draws is on the chat's
/// [SidebarChatMeta].
class SidebarChatIndicator extends StatelessWidget {
  const SidebarChatIndicator(this.meta, {super.key});

  final SidebarChatMeta meta;

  @override
  Widget build(BuildContext context) {
    if (meta.turnRunning) {
      return const CircularProgressIndicator(strokeWidth: 2);
    }
    final scheme = Theme.of(context).colorScheme;
    if (meta.waiting) {
      final mark = Icon(
        Icons.question_mark,
        size: meta.background > 0 ? 8 : 14,
        color: scheme.primary,
      );
      return meta.background > 0 ? _Working(child: mark) : mark;
    }
    if (meta.background > 0) {
      return _Working(
        child: Text(
          "${meta.background}",
          style: TextStyle(
            fontSize: 9,
            height: 1,
            fontWeight: FontWeight.w700,
            color: scheme.onSurfaceVariant,
          ),
        ),
      );
    }
    if (meta.browser) {
      return const _Working(
        child: Text("🪐", style: TextStyle(fontSize: 9, height: 1)),
      );
    }
    if (meta.done) {
      return Icon(Icons.circle, size: 10, color: Edition.of(context).success);
    }
    return const SizedBox.shrink();
  }
}

/// A spinner with [child] at its centre, for the work a chat has running
/// beyond a turn of its own.
class _Working extends StatelessWidget {
  const _Working({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: 16,
    child: Stack(
      alignment: Alignment.center,
      children: [
        const Positioned.fill(child: CircularProgressIndicator(strokeWidth: 2)),
        Padding(
          padding: const EdgeInsets.all(3),
          child: FittedBox(fit: BoxFit.scaleDown, child: child),
        ),
      ],
    ),
  );
}
