import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/view/widgets/page_bar.dart";

import "package:entoli_core/view/widgets/paper_slip.dart";
import "package:entoli_core/view/widgets/side_panel_frame.dart";
import "settings_category.dart";
import "settings_pages.dart";

class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key, this.initialCategory, this.focus = false});

  final SettingsCategory? initialCategory;

  /// Pushed for one category — the welcome tour's setup rows, the Byte Repair
  /// bar — rather than arrived at through the settings list. That category is
  /// the whole page on a wide window too, with nothing behind it: back leaves
  /// settings rather than a list it skipped, and the panel is not drawn
  /// beside what it was not used to pick.
  final bool focus;

  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage> {
  /// General until something else is picked, so a wide window always has a
  /// category beside the list and a narrow one has it highlighted there.
  late SettingsCategory _category =
      widget.initialCategory ?? SettingsCategory.general;

  /// Whether the category is in front of the list in a narrow window. Kept
  /// whatever the width, so a window narrowed after a pick lands on what the
  /// user was reading rather than back on the list. A named category opens
  /// in front; otherwise the list is what settings shows first.
  late bool _categoryShown = widget.initialCategory != null;

  /// Back from a category to the list, by the bar's button or the back key.
  void _showList() => setState(() => _categoryShown = false);

  @override
  Widget build(BuildContext context) {
    // A category this platform does not offer is not opened, whoever names it.
    if (widget.initialCategory case final initial?
        when widget.focus && initial.offered(ref)) {
      return PopScope(
        canPop: !initial.held(ref),
        child: Scaffold(
          appBar: PageBar(title: initial.label),
          body: _categoryBody(initial),
        ),
      );
    }
    final category = _category.offered(ref)
        ? _category
        : SettingsCategory.general;
    // Held, every way out is shut: back, the bar's button and another pick.
    final held = category.held(ref);
    return PopScope(
      canPop: !held,
      child: SidePanelFrame(
        narrow: SidePanelNarrow.page,
        contentShown: _categoryShown,
        onHideContent: held ? null : _showList,
        // The list is settings' own structure, so it is never hidden: nothing
        // takes the bar's leading slot from its back button. In front of the
        // list the button is drawn whatever is under the route, since it goes
        // back to the list rather than out of settings.
        bar: (mode) => mode == SidePanelMode.contentPage
            ? PageBar(title: category.label, onBack: held ? null : _showList)
            : PageBar(title: "Settings"),
        panel: _Categories(
          selected: category,
          onSelect: (picked) {
            if (held) return;
            setState(() {
              _category = picked;
              _categoryShown = true;
            });
          },
        ),
        child: _categoryBody(category, key: ValueKey(category)),
      ),
    );
  }
}

Widget _categoryBody(SettingsCategory category, {Key? key}) =>
    settingsCategoryBody(category, key: key);

/// The categories as a list: beside the page where there is room for one, and
/// the page itself where there is not. Material, not Scaffold, since the
/// frame owns that.
class _Categories extends ConsumerWidget {
  const _Categories({required this.selected, required this.onSelect});

  final SettingsCategory selected;
  final ValueChanged<SettingsCategory> onSelect;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Material(
    type: MaterialType.transparency,
    child: SafeArea(
      child: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        children: [
          for (final category in SettingsCategory.values)
            if (category.offered(ref)) ...[
              if (category.dividerAbove) const Divider(),
              PaperSlip(
                raised: category == selected,
                child: ListTile(
                  selected: category == selected,
                  leading: Icon(category.icon),
                  title: Text(category.label),
                  onTap: () => onSelect(category),
                ),
              ),
            ],
        ],
      ),
    ),
  );
}
