import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_riverpod/misc.dart"
    show ProviderListenable, ProviderOrFamily;
import "package:entoli_core/transcript/reader.dart"
    show SettingReader, WidgetReader;
import "package:entoli_core/model/log.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/busy.dart";
import "package:entoli_core/view/widgets/notice.dart";

import "../../app/settings/advanced.dart";
import "../../app/settings/scope.dart";
import "../../providers.dart" show showAdvancedProvider;
import "../widgets/resettable_field.dart";
import "scope_of.dart";
import "settings_part_page.dart";

/// A row of advanced settings: drawn while Advanced Settings is shown, or
/// while its level holds something other than the default, with a reset
/// while it holds anything. Like any row it is drawn only where the filters
/// let it through. Put back to its default with Advanced Settings hidden, it
/// goes, and the filter's notice says where it went.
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

  /// Pointers down on the row, which hold it ([heldRowsProvider]).
  int _pointers = 0;

  /// The row's id while a finger holds it drawn only for its change.
  String? _heldId;

  late final _heldRows = ref.read(heldRowsProvider.notifier);

  /// The Undo of the last reset run in the row, for the notice that says
  /// it hid.
  VoidCallback? _undo;

  @override
  Widget build(BuildContext context) {
    if (_Inside.isAbove(context)) return widget.child;
    final scope = scopeOf(ref, widget.at);
    final (sight, verdict) = _judge(WidgetReader(ref), scope);
    final held = _heldId != null;
    final drawn = held || verdict.shown;
    if (!held) {
      if (_drawnForChange && !verdict.shown) _sayHidden(verdict);
      _drawnForChange = verdict.shown && sight.drawnOnlyForChange;
    }
    if (!drawn) return const SizedBox.shrink();
    final child = Listener(
      onPointerDown: (_) {
        _pointers++;
        // A new touch is a new change: an earlier reset's Undo is not its.
        _undo = null;
        if (_pointers == 1 && _drawnForChange) {
          final id = SettingsRow(widget.values, at: widget.at).id;
          _heldId = id;
          _heldRows.hold(id);
        }
      },
      onPointerUp: (_) => _released(),
      onPointerCancel: (_) => _released(),
      child: _Inside(child: widget.child),
    );
    return ResetListener(
      onReset: (reset) => _undo = reset.undo,
      child: !sight.hasReset || widget.ownReset
          ? child
          : ResettableField(
              reset: sight.offersReset ? _resetOf(scope) : null,
              child: child,
            ),
    );
  }

  /// The row's own reset: every value back to its default, and an Undo
  /// where that is all it does.
  Reset _resetOf(SettingsScope scope) {
    final held = {
      for (final value in widget.values)
        for (final key in value.defaultAt(scope).keys) key: scope.own(key),
    };
    return Reset(
      title: widget.title,
      to: const TheDefault(),
      restore: () => guarded(context, () => _reset(scope)),
      undo: widget.reset == null
          ? () => guarded(context, () => scope.writeAll(held))
          : null,
    );
  }

  void _released() {
    _pointers--;
    if (_pointers > 0) return;
    if (_heldId case final id?) {
      _heldId = null;
      _heldRows.release(id);
    }
    if (mounted) setState(() {});
  }

  /// A row drawn only for its change that goes with its section is not
  /// built again to see it went, so it looks as it is taken away.
  @override
  void deactivate() {
    if (_drawnForChange && _heldId == null) {
      try {
        final reader = _Reading(ref);
        final (_, verdict) = _judge(reader, scopeAt(reader, widget.at));
        if (!verdict.shown) _sayHidden(verdict);
      } catch (e) {
        // The level may have gone with the page, a project deleted.
        logFailure("ui", "a row going could not be judged", e);
      }
    }
    super.deactivate();
  }

  /// How the row stands at [scope], and the filters' verdict on it.
  (AdvancedSight, SettingsVerdict) _judge(
    SettingReader reader,
    SettingsScope scope,
  ) {
    final sight = AdvancedSight.of(
      widget.values,
      scope,
      showAll: reader.watch(showAdvancedProvider),
    );
    return (
      sight,
      _SeenRow(widget.values, sight, at: widget.at).verdict(reader),
    );
  }

  @override
  void dispose() {
    // Not while the tree is being torn down, which a provider must not
    // change under.
    if (_heldId case final id?) Future.microtask(() => _heldRows.release(id));
    super.dispose();
  }

  Future<void> _reset(SettingsScope scope) =>
      widget.reset?.call() ??
      scope.writeAll({
        for (final value in widget.values) ...value.defaultAt(scope),
      });

  /// Says why the row went, with the Undo of the reset that took it. The
  /// row may be going with its section, so it is said where the row is now.
  void _sayHidden(SettingsVerdict verdict) {
    final notice = verdict.notice;
    if (notice == null) return;
    final say = notifyLater(context);
    final tr = context.tr;
    final message = notice(widget.title).said(tr);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final undo = _undo;
      _undo = null;
      say(
        message,
        action: undo == null ? null : (label: tr.common.undo, onPressed: undo),
      );
    });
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

/// A row whose sight is already worked out, so the filters reuse it.
class _SeenRow extends SettingsRow {
  const _SeenRow(super.values, this.seen, {super.at});

  final AdvancedSight seen;

  @override
  AdvancedSight sight(SettingReader reader) => seen;

  // The row keeps itself drawn while held, and says so when let go.
  @override
  bool advancedDrawn(SettingReader reader) => seen.drawn;
}

/// Reads without watching, for a widget being taken away.
final class _Reading implements SettingReader {
  const _Reading(this.ref);

  final WidgetRef ref;

  @override
  T watch<T>(ProviderListenable<T> provider) => ref.read(provider);

  @override
  T read<T>(ProviderListenable<T> provider) => ref.read(provider);

  @override
  void invalidate(ProviderOrFamily provider) => ref.invalidate(provider);
}
