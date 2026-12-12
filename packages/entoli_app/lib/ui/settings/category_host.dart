import "package:entoli_core/view/widgets/page_bar.dart";
import "package:flutter/widgets.dart";

/// What Settings offers the category it shows: its title bar's actions, and
/// a check for edits only Save writes, which Settings asks about before
/// leaving the category for another, the list, or out.
class SettingsCategoryHost extends InheritedWidget {
  const SettingsCategoryHost({
    super.key,
    required this.actions,
    required this.track,
    required super.child,
  });

  /// The bar's actions for the category; Settings clears them as it moves.
  final ValueNotifier<List<PageAction>> actions;

  /// Registers the category's check for unsaved edits; null unregisters.
  final void Function(bool Function()? edited) track;

  static SettingsCategoryHost? of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<SettingsCategoryHost>();

  @override
  bool updateShouldNotify(SettingsCategoryHost old) => false;
}
