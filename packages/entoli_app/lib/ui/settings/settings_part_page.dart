import "package:entoli_core/transcript/reader.dart" show WidgetReader;
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "package:entoli_core/model/settings/setting.dart";

import "../../app/settings/advanced.dart";
import "../../app/settings/settings_part.dart";
import "settings_category.dart";

export "../../app/settings/settings_part.dart";

/// A category's page: its [sections], each drawn where it passes the
/// filters, with a divider between two that are. All of it is decided
/// before anything is built, and a page none of whose sections passes is
/// not offered at all.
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
    assert(
      sections.map((s) => s.id).toSet().length == sections.length,
      "a page's sections have ids of their own, which key them",
    );
    if (!scrolls) {
      assert(sections.length == 1, "a page that scrolls itself is one section");
      return passing.isEmpty ? const SizedBox.shrink() : passing.single.child;
    }
    return _SectionList(sections: passing);
  }
}

/// One section of a category's page: [child], drawn where it passes the
/// filters. A section the device may not support says so by overriding
/// [supported].
class SettingsSection with SettingsPart {
  const SettingsSection(this.id, Widget child)
    : _child = child,
      header = null,
      rows = const [];

  /// [rows] under [header], drawn while one of them is, so it goes with the
  /// last. A row the device cannot do is not built.
  const SettingsSection.ofRows(this.id, {this.header, required this.rows})
    : _child = null;

  @override
  final String id;

  final Widget? _child;

  final WidgetBuilder? header;

  Widget get child => _child ?? _Rows(header: header, rows: rows);

  /// The rows it is made of, judged before it is built.
  final List<SettingsRowWidget> rows;

  @override
  List<SettingsPart> get parts {
    // No parts would pass it as a leaf.
    assert(_child != null || rows.isNotEmpty, "a section of rows has rows");
    return rows;
  }
}

/// A row of Settings as a widget, judged by what it sets before it is
/// built, so its section knows whether it is drawn.
abstract class SettingsRowWidget extends ConsumerWidget
    with SettingsPart, SettingsRowPart {
  const SettingsRowWidget({super.key});
}

/// A row over one [setting], the usual kind.
abstract class OneSettingRow<T extends Object> extends SettingsRowWidget {
  const OneSettingRow({super.key});

  Setting<T> get setting;

  @override
  List<AdvancedValue> get values => [AdvancedSetting(setting)];
}

class _Rows extends ConsumerWidget {
  const _Rows({required this.header, required this.rows});

  final WidgetBuilder? header;
  final List<SettingsRowWidget> rows;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final reader = WidgetReader(ref);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ?header?.call(context),
        for (final row in rows)
          if (row.supported(reader)) row,
      ],
    );
  }
}

/// [child] where [part] passes the filters, nothing where it does not.
class Filtered extends ConsumerWidget {
  const Filtered({super.key, required this.part, required this.child});

  final SettingsPart part;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      part.verdict(WidgetReader(ref)).shown ? child : const SizedBox.shrink();
}

/// [sections] as one list, a divider between each two.
class _SectionList extends StatelessWidget {
  const _SectionList({required this.sections});

  final List<SettingsSection> sections;

  // A screen reader counts the sections, not the dividers between them.
  // Keyed, so a section coming or going leaves the others' state alone.
  @override
  Widget build(BuildContext context) => ListView(
    addSemanticIndexes: false,
    semanticChildCount: sections.length,
    children: [
      for (final (i, section) in sections.indexed) ...[
        if (i > 0) const Divider(),
        IndexedSemantics(
          key: ValueKey(section.id),
          index: i,
          child: section.child,
        ),
      ],
    ],
  );
}
