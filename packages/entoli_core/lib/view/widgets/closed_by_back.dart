import "package:flutter/material.dart";

/// What a drawer holds, for the back key to close it.
///
/// Claims the key from Android, which the drawer's own `LocalHistoryEntry` does
/// not — see `packages/entoli_app/lib/ui/chat/AGENTS.md`. Deleting this as dead
/// code is how it shipped broken once.
class ClosedByBack extends StatelessWidget {
  const ClosedByBack({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    // True when the route popped anyway, and then there is nothing to close.
    onPopInvokedWithResult: (didPop, _) {
      if (didPop) return;
      context.findAncestorStateOfType<DrawerControllerState>()?.close();
    },
    child: child,
  );
}
