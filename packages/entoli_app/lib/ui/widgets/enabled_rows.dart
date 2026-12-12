import "package:flutter/widgets.dart";

/// Whether the settings rows under it can be changed: off, each shared control
/// draws itself disabled and keeps its value. For the rows another row turns
/// off; see "Disabled or hidden" in
/// `packages/entoli_app/lib/ui/settings/AGENTS.md`. Nested, an inner one cannot
/// turn back on what an outer one turned off.
class EnabledRows extends StatelessWidget {
  const EnabledRows({super.key, required this.enabled, required this.child});

  final bool enabled;
  final Widget child;

  /// Whether the rows at [context] can be changed; true under none.
  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_EnabledScope>()?.enabled ??
      true;

  @override
  Widget build(BuildContext context) =>
      _EnabledScope(enabled: enabled && of(context), child: child);
}

class _EnabledScope extends InheritedWidget {
  const _EnabledScope({required this.enabled, required super.child});

  final bool enabled;

  @override
  bool updateShouldNotify(_EnabledScope old) => enabled != old.enabled;
}
