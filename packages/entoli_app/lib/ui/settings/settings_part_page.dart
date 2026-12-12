import "package:entoli_core/transcript/reader.dart" show WidgetReader;
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../app/settings/advanced.dart";
import "../../app/settings/scope.dart";
import "../../app/settings/settings_part.dart";
import "settings_category.dart";

export "../../app/settings/settings_part.dart";

/// A category's page: its [sections], each drawn where it passes the
/// filters, with a divider between two that are. A page none of whose
/// sections is drawn is not offered at all.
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
    final shown = [for (final s in sections) s.verdict(reader).shown];
    if (!scrolls) {
      final i = shown.indexOf(true);
      return i < 0 ? const SizedBox.shrink() : sections[i].child;
    }
    var drawn = 0;
    return ListView(
      children: [
        for (final (i, section) in sections.indexed) ...[
          if (shown[i] && drawn++ > 0) const Divider(),
          // A hidden section stays built, so a row that a change of the
          // user's takes away with it can still say why.
          Visibility(
            key: ValueKey(section.id),
            visible: shown[i],
            maintainState: true,
            child: section.child,
          ),
        ],
      ],
    );
  }
}

/// One section of a category's page: [child], drawn where it passes the
/// filters. A section the device may not support says so by overriding
/// [supported].
class SettingsSection with SettingsPart {
  const SettingsSection(
    this.id,
    this.child, {
    this.values = const [],
    this.at = const AppAddress(),
  });

  @override
  final String id;

  final Widget child;

  @override
  final List<AdvancedValue> values;

  @override
  final ScopeAddress at;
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
