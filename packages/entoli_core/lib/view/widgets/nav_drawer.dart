import "package:flutter/material.dart";

/// Where a panel beside the content stops fitting. The chat's sidebar becomes a
/// drawer here; the settings page's categories become a page of their own.
const double navBreakpoint = 900.0;

/// A docked panel's width, the same for both of them.
const double navPanelWidth = 280.0;

/// Material's compact breakpoint — a phone, either way up.
const double compactWidth = 600.0;

/// Picking something in a nav panel should reveal it, and as a drawer the panel
/// is sitting over the thing it is revealing. Takes the tapped tile's own
/// context, which is the one below the Scaffold; docked, and with nothing open,
/// `closeDrawer` is already a no-op.
void closeNavDrawer(BuildContext context) =>
    Scaffold.maybeOf(context)?.closeDrawer();

/// A navigation panel as a page's drawer, taking the whole screen where a panel
/// of the usual width would leave a sliver of the page behind, and closed by
/// the back key rather than leaving the app.
class NavDrawer extends StatelessWidget {
  const NavDrawer({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    return Drawer(
      width: width < compactWidth ? width : null,
      child: ClosedByBack(
        onBack: () => Scaffold.of(context).closeDrawer(),
        child: child,
      ),
    );
  }
}

/// What an open drawer holds, for the back key to close it.
///
/// Claims the key from Android, which the drawer's own `LocalHistoryEntry`
/// does not — see AGENTS.md. Deleting this as dead code is how it shipped
/// broken once.
class ClosedByBack extends StatelessWidget {
  const ClosedByBack({super.key, required this.onBack, required this.child});

  final VoidCallback onBack;
  final Widget child;

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    // True when the route popped anyway, and then there is nothing to close.
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) onBack();
    },
    child: child,
  );
}
