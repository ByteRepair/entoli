import "package:entoli_core/transcript/reader.dart" show WidgetReader;
import "package:flutter/foundation.dart" show listEquals;
import "package:flutter/material.dart";
import "package:flutter/rendering.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../app/settings/settings_part.dart";
import "settings_category.dart";

export "../../app/settings/settings_part.dart";

/// A category's page: its [sections], each drawn where it passes the
/// filters and, for one of rows only, while one of them is, with a divider
/// between two that are. A page none of whose sections passes is not offered at all.
abstract class SettingsCategoryPage extends ConsumerWidget with SettingsPart {
  const SettingsCategoryPage({super.key});

  SettingsCategory get category;

  List<SettingsSection> get sections;

  @override
  String get id => category.name;

  @override
  List<SettingsPart> get parts => sections;

  /// Whether the page is one list. A page that scrolls itself, to keep a
  /// footer in place, is its one section drawn as it is.
  bool get scrolls => true;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final reader = WidgetReader(ref);
    final passing = [
      for (final section in sections)
        if (section.verdict(reader).shown) section,
    ];
    if (!scrolls) {
      assert(
        sections.length == 1 && !sections.single.ofRows,
        "a page that scrolls itself is one section, and not one of rows "
        "only: there is no list to hear its rows",
      );
      return passing.isEmpty ? const SizedBox.shrink() : passing.single.child;
    }
    return _SectionList(sections: passing);
  }
}

/// One section of a category's page: [child], drawn where it passes the
/// filters. A section the device may not support says so by overriding
/// [supported].
class SettingsSection with SettingsPart {
  const SettingsSection(this.id, this.child) : ofRows = false;

  /// A section that is nothing but its rows, under a header: drawn while
  /// one of them is, so it goes with the last.
  const SettingsSection.ofRows(this.id, this.child) : ofRows = true;

  @override
  final String id;

  final Widget child;

  /// Whether nothing but rows is in [child]. A section with anything else in
  /// it stays when its rows go.
  final bool ofRows;
}

/// [child] where [part] passes the filters, nothing where it does not.
class Filtered extends ConsumerStatefulWidget {
  const Filtered({super.key, required this.part, required this.child});

  final SettingsPart part;
  final Widget child;

  @override
  ConsumerState<Filtered> createState() => _FilteredState();
}

class _FilteredState extends ConsumerState<Filtered> with SectionRow {
  @override
  Widget build(BuildContext context) {
    final shown = widget.part.verdict(WidgetReader(ref)).shown;
    reportDrawn(shown);
    return shown ? widget.child : const SizedBox.shrink();
  }
}

/// A row's state, telling the [SettingsSection.ofRows] it is in whether it
/// is drawn.
mixin SectionRow<T extends StatefulWidget> on State<T> {
  void reportDrawn(bool drawn) => SectionRows.of(context)?.report(this, drawn);

  @override
  void deactivate() {
    SectionRows.of(context)?.forget(this);
    super.deactivate();
  }
}

/// Which of a [SettingsSection.ofRows]'s rows are drawn. Each row says so as
/// it builds, and the section, which reads it at layout, takes no room while
/// none is: so it goes with its last row, with no list of its rows to keep.
class SectionRows extends ChangeNotifier {
  final _rows = <Object, bool>{};

  bool get anyShown => _rows.values.any((shown) => shown);

  /// Whether its rows have had a frame to report. Until then a screen
  /// reader's count takes it as drawn, as it mostly is.
  bool _settled = false;

  static SectionRows? of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<_SectionRowsScope>()?.rows;

  void report(Object row, bool shown) {
    if (_rows[row] == shown) return;
    final before = anyShown;
    _rows[row] = shown;
    if (anyShown != before) notifyListeners();
  }

  void forget(Object row) {
    final before = anyShown;
    if (_rows.remove(row) != null && anyShown != before) notifyListeners();
  }
}

class _SectionRowsScope extends InheritedWidget {
  const _SectionRowsScope({required this.rows, required super.child});

  final SectionRows rows;

  @override
  bool updateShouldNotify(_SectionRowsScope old) => rows != old.rows;
}

/// [sections] as one list, a divider before each drawn one that follows
/// another. Whether a section is drawn is known only once its rows have
/// built, so the sections and dividers decide at layout. They are one
/// column, built whole, as a lazy list would lay out a divider before the
/// section after it had built.
class _SectionList extends StatefulWidget {
  const _SectionList({required this.sections});

  final List<SettingsSection> sections;

  @override
  State<_SectionList> createState() => _SectionListState();
}

class _SectionListState extends State<_SectionList> {
  final _rows = <String, SectionRows>{};

  /// What the last build counted drawn, for a screen reader: its count,
  /// unlike what is drawn, is not decided at layout.
  var _counted = <bool>[];

  /// Whether a recount is due after this frame.
  bool _recount = false;

  SectionRows _rowsOf(SettingsSection section) => _rows.putIfAbsent(
    section.id,
    () => SectionRows()..addListener(_recountAfterFrame),
  );

  /// Settles every section and rebuilds where the count was wrong.
  void _recountAfterFrame() {
    if (_recount) return;
    _recount = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _recount = false;
      if (!mounted) return;
      for (final rows in _rows.values) {
        rows._settled = true;
      }
      final drawn = [
        for (final section in widget.sections)
          _rows[section.id]?.anyShown ?? true,
      ];
      if (!listEquals(drawn, _counted)) setState(() {});
    });
  }

  @override
  void didUpdateWidget(_SectionList old) {
    super.didUpdateWidget(old);
    final ids = {for (final section in widget.sections) section.id};
    final gone = [
      for (final MapEntry(:key, :value) in _rows.entries)
        if (!ids.contains(key)) value,
    ];
    _rows.removeWhere((id, _) => !ids.contains(id));
    // After the frame: the rows leaving with it still forget themselves.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final rows in gone) {
        rows.dispose();
      }
    });
  }

  @override
  void dispose() {
    for (final rows in _rows.values) {
      rows.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rows = [
      for (final section in widget.sections)
        section.ofRows ? _rowsOf(section) : null,
    ];
    bool drawn(int i) => switch (rows[i]) {
      final rows? => !rows._settled || rows.anyShown,
      null => true,
    };
    if (rows.any((rows) => rows != null && !rows._settled)) {
      _recountAfterFrame();
    }
    // A screen reader counts the drawn sections, as it counted the list's
    // children before they were one column.
    _counted = [for (var i = 0; i < rows.length; i++) drawn(i)];
    var count = 0;
    final index = [for (final drawn in _counted) drawn ? count++ : null];
    return ListView(
      addSemanticIndexes: false,
      semanticChildCount: count,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (i, section) in widget.sections.indexed) ...[
              if (i > 0)
                _DrawnWhile(rows, i, divider: true, child: const Divider()),
              _DrawnWhile(
                rows,
                i,
                key: ValueKey(section.id),
                child: IndexedSemantics(
                  index: index[i] ?? 0,
                  child: switch (rows[i]) {
                    final rows? => _SectionRowsScope(
                      rows: rows,
                      child: section.child,
                    ),
                    null => section.child,
                  },
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }
}

/// Section [at] of the list, or with [divider] the divider before it,
/// given every section's [rows] (null for one always drawn). It takes no
/// room, paint or semantics while hidden, which is asked at layout whenever
/// the rows it depends on change. It stays built either way, so its rows go
/// on reporting.
class _DrawnWhile extends SingleChildRenderObjectWidget {
  const _DrawnWhile(
    this.rows,
    this.at, {
    this.divider = false,
    super.key,
    super.child,
  });

  final List<SectionRows?> rows;
  final int at;

  /// Drawn while section [at] is and one before it is.
  final bool divider;

  @override
  SingleChildRenderObjectElement createElement() => _DrawnWhileElement(this);

  @override
  _RenderDrawnWhile createRenderObject(BuildContext context) =>
      _RenderDrawnWhile(rows, at, divider);

  @override
  void updateRenderObject(BuildContext context, _RenderDrawnWhile render) =>
      render.update(rows, at, divider);
}

/// Tells finders what is hidden is offstage, as [Offstage] does.
class _DrawnWhileElement extends SingleChildRenderObjectElement {
  _DrawnWhileElement(super.widget);

  @override
  void debugVisitOnstageChildren(ElementVisitor visitor) {
    if (!(renderObject as _RenderDrawnWhile)._hidden) {
      super.debugVisitOnstageChildren(visitor);
    }
  }
}

class _RenderDrawnWhile extends RenderProxyBox {
  _RenderDrawnWhile(this._rows, this._at, this._divider);

  List<SectionRows?> _rows;
  int _at;
  bool _divider;
  bool _hidden = false;

  bool _drawn(int i) => _rows[i]?.anyShown ?? true;

  bool get _shown =>
      _drawn(_at) && (!_divider || Iterable<int>.generate(_at).any(_drawn));

  Iterable<SectionRows> get _heard =>
      (_divider ? _rows.take(_at + 1) : [_rows[_at]]).nonNulls;

  void update(List<SectionRows?> rows, int at, bool divider) {
    if (listEquals(rows, _rows) && at == _at && divider == _divider) return;
    if (attached) _listen(false);
    _rows = rows;
    _at = at;
    _divider = divider;
    if (attached) _listen(true);
    _changed();
  }

  void _listen(bool on) {
    for (final rows in _heard) {
      on ? rows.addListener(_changed) : rows.removeListener(_changed);
    }
  }

  void _changed() {
    markNeedsLayout();
    markNeedsSemanticsUpdate();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _listen(true);
  }

  @override
  void detach() {
    _listen(false);
    super.detach();
  }

  @override
  void performLayout() {
    _hidden = !_shown;
    if (!_hidden) return super.performLayout();
    child?.layout(constraints);
    size = constraints.smallest;
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (!_hidden) super.paint(context, offset);
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      !_hidden && super.hitTestChildren(result, position: position);

  @override
  void visitChildrenForSemantics(RenderObjectVisitor visitor) {
    if (!_hidden) super.visitChildrenForSemantics(visitor);
  }
}
