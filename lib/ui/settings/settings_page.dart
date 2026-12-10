import "package:entoli_core/model/l10n/phrases.dart";
import "package:flutter/foundation.dart" show ValueListenable;
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/discard_guard.dart";
import "package:entoli_core/view/widgets/page_bar.dart";
import "package:entoli_core/view/widgets/paper_slip.dart";
import "package:entoli_core/view/widgets/side_panel_frame.dart";

import "category_host.dart";
import "profile_card.dart";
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

  /// The open category's unsaved edits, where it has a draft.
  bool Function()? _edited;

  /// The open category's own actions in the bar.
  final _actions = ValueNotifier<List<PageAction>>(const []);

  @override
  void dispose() {
    _actions.dispose();
    super.dispose();
  }

  void _track(bool Function()? edited) {
    if (identical(edited, _edited)) return;
    _edited = edited;
    // Registered from a child's lifecycle, so the rebuild waits a frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
  }

  /// Checked before awaiting a confirm, so leaving with nothing unsaved
  /// stays synchronous and a transition starts this frame.
  bool get _unsaved => _edited?.call() ?? false;

  /// Back from a category to the list, by the bar's button or the back key.
  /// Synchronous where nothing is unsaved, so the frame's transition starts
  /// on this frame.
  Future<void> _showList() async {
    if (_unsaved && !await confirmDiscard(context) || !mounted) return;
    setState(() => _categoryShown = false);
  }

  /// Out of Settings, past a draft the user agrees to drop. In front of the
  /// list back is the frame's, which goes to the list by [_showList].
  Future<void> _popped(BuildContext context, bool didPop) async {
    if (didPop) return;
    if (_unsaved && !await confirmDiscard(context) || !context.mounted) return;
    Navigator.of(context).pop();
  }

  Widget _host(Widget body) => SettingsCategoryHost(
    actions: _actions,
    track: _track,
    child: Builder(
      builder: (context) {
        final frames =
            SidePanelFrame.of(context)?.mode == SidePanelMode.contentPage;
        return PopScope(
          canPop: _edited == null,
          onPopInvokedWithResult: frames
              ? null
              : (didPop, _) => _popped(context, didPop),
          child: body,
        );
      },
    ),
  );

  @override
  Widget build(BuildContext context) {
    // A category this platform does not offer is not opened, whoever names it.
    if (widget.initialCategory case final initial?
        when widget.focus && initial.offered(ref)) {
      final held = initial.held(ref);
      return PopScope(
        canPop: !held,
        child: Scaffold(
          appBar: _Bar(title: context.tr(initial.label), actions: _actions),
          body: _host(_categoryBody(initial)),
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
        narrow: SidePanelNarrow.page(
          contentShown: _categoryShown,
          onHideContent: held ? null : _showList,
        ),
        // The list is settings' own structure, so it is never hidden: nothing
        // takes the bar's leading slot from its back button. In front of the
        // list the button is drawn whatever is under the route, since it goes
        // back to the list rather than out of settings.
        bar: (mode) => switch (mode) {
          SidePanelMode.contentPage => _Bar(
            title: context.tr(category.label),
            onBack: held ? null : _showList,
            actions: _actions,
          ),
          SidePanelMode.panelPage => PageBar(
            title: context.tr(CommonPhrase.settings),
          ),
          _ => _Bar(
            title: context.tr(CommonPhrase.settings),
            actions: _actions,
          ),
        },
        panel: _Categories(
          selected: category,
          onSelect: (picked) async {
            if (held) return;
            if (picked != category &&
                _unsaved &&
                !await confirmDiscard(context)) {
              return;
            }
            if (!mounted) return;
            setState(() {
              if (picked != category) _actions.value = const [];
              _category = picked;
              _categoryShown = true;
            });
          },
        ),
        child: _host(_categoryBody(category, key: ValueKey(category))),
      ),
    );
  }
}

/// Settings' bar, holding what the open category put in [actions].
class _Bar extends StatelessWidget implements PreferredSizeWidget {
  const _Bar({required this.title, required this.actions, this.onBack});

  final String title;
  final ValueListenable<List<PageAction>> actions;
  final VoidCallback? onBack;

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: actions,
    builder: (context, actions, _) =>
        PageBar(title: title, onBack: onBack, actions: actions),
  );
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
  Widget build(BuildContext context, WidgetRef ref) {
    final tiles = <Widget>[];
    // A group's divider belongs to its first offered tile, which is not the
    // one declaring it when that one is hidden.
    var dividerPending = false;
    for (final category in SettingsCategory.values) {
      if (category == SettingsCategory.profile) continue;
      dividerPending |= category.dividerAbove;
      if (!category.offered(ref)) continue;
      if (dividerPending) tiles.add(const Divider());
      dividerPending = false;
      tiles.add(
        PaperSlip(
          raised: category == selected,
          child: ListTile(
            selected: category == selected,
            leading: Icon(category.icon),
            title: Text(context.tr(category.label)),
            onTap: () => onSelect(category),
          ),
        ),
      );
    }
    return Material(
      type: MaterialType.transparency,
      child: SafeArea(
        child: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          children: [
            ProfileCard(
              selected: selected == SettingsCategory.profile,
              onTap: () => onSelect(SettingsCategory.profile),
            ),
            ...tiles,
          ],
        ),
      ),
    );
  }
}
