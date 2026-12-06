import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/view/widgets/busy.dart";
import "package:entoli_core/view/widgets/notice.dart";

import "../../app/settings/advanced.dart";
import "../../app/settings/model_roles.dart" show ModelRoleKeys;
import "../../app/settings/scope.dart";
import "../../providers.dart" show appSettingsProvider, showAdvancedProvider;
import "../widgets/resettable_field.dart";
import "scope_of.dart";

/// The model role at [keys] as an advanced value, its default what the app
/// would pick now.
AdvancedModel advancedModelOf(WidgetRef ref, ModelRoleKeys keys) {
  final settings = ref.read(appSettingsProvider.notifier);
  return AdvancedModel(keys, () => settings.roleDefault(keys));
}

/// How [values] at [scope] are drawn, as Advanced Settings stands.
AdvancedSight _sightOf(
  WidgetRef ref,
  List<AdvancedValue> values,
  SettingsScope scope,
) => AdvancedSight.of(values, scope, showAll: ref.watch(showAdvancedProvider));

/// A row of advanced settings: drawn while Advanced Settings is shown, or
/// while its level holds something other than the default, with a reset
/// while it holds anything. Put back to its default with Advanced Settings hidden, it goes,
/// and a notice says where it went.
///
/// Inside another, it draws [child] as it is: the outer row, which holds
/// the header and notes around the control, decides for both.
class AdvancedRow extends ConsumerStatefulWidget {
  const AdvancedRow({
    super.key,
    required this.title,
    required this.values,
    required this.at,
    required this.child,
    this.ownReset = false,
    this.reset,
  });

  /// The row's name, for the notice.
  final String title;
  final List<AdvancedValue> values;
  final ScopeAddress at;
  final Widget child;

  /// Whether [child] draws a reset of its own, which then stands for ours.
  final bool ownReset;

  /// What the reset does where it is more than writing the defaults.
  final Future<void> Function()? reset;

  @override
  ConsumerState<AdvancedRow> createState() => _AdvancedRowState();
}

class _AdvancedRowState extends ConsumerState<AdvancedRow> {
  /// Whether the last build drew the row only because it was changed.
  bool _drawnForChange = false;

  /// Pointers down on the row. A slider writes as it is dragged, and one
  /// passing its default must not take the row out from under the finger.
  int _pointers = 0;

  @override
  Widget build(BuildContext context) {
    if (_Inside.isAbove(context)) return widget.child;
    final scope = scopeOf(ref, widget.at);
    final sight = _sightOf(ref, widget.values, scope);
    final held = _drawnForChange && _pointers > 0;
    if (!held) {
      if (_drawnForChange && !sight.drawn) _sayHidden();
      _drawnForChange = sight.drawnOnlyForChange;
      if (!sight.drawn) return const SizedBox.shrink();
    }
    final child = Listener(
      onPointerDown: (_) => _pointers++,
      onPointerUp: (_) => _released(),
      onPointerCancel: (_) => _released(),
      child: _Inside(child: widget.child),
    );
    if (!sight.hasReset || widget.ownReset) return child;
    return ResettableField(
      onReset: sight.offersReset
          ? () => guarded(context, () => _reset(scope))
          : null,
      child: child,
    );
  }

  void _released() {
    _pointers--;
    if (_pointers == 0 && mounted) setState(() {});
  }

  Future<void> _reset(SettingsScope scope) =>
      widget.reset?.call() ??
      scope.writeAll({
        for (final value in widget.values) ...value.defaultAt(scope),
      });

  void _sayHidden() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted) return;
    notify(
      context,
      "${widget.title} is an advanced setting. It is back to its default "
      "and hidden; Settings > General > Advanced Settings shows it.",
    );
  });
}

/// A section's header over rows that hide one by one: drawn while any of
/// [values] is.
class AdvancedHeader extends ConsumerWidget {
  const AdvancedHeader({
    super.key,
    required this.values,
    required this.at,
    required this.child,
  });

  final List<AdvancedValue> values;
  final ScopeAddress at;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sight = _sightOf(ref, values, scopeOf(ref, at));
    return sight.drawn ? child : const SizedBox.shrink();
  }
}

/// Draws [child] whole, its advanced rows included: for the welcome tour,
/// which is not Settings and offers what it shows.
class AdvancedShown extends StatelessWidget {
  const AdvancedShown({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => _Inside(child: child);
}

/// Marks what an [AdvancedRow] draws, so a row inside it leaves the
/// deciding to it.
class _Inside extends InheritedWidget {
  const _Inside({required super.child});

  static bool isAbove(BuildContext context) =>
      context.getInheritedWidgetOfExactType<_Inside>() != null;

  @override
  bool updateShouldNotify(_Inside oldWidget) => false;
}
