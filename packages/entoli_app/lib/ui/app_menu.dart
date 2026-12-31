import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/ui_hold.dart" show UiHold;
import "package:flutter/services.dart";
import "package:flutter/widgets.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../app/app_menus.dart";
import "../providers.dart";
import "app_command.dart";
import "commands.dart";

/// [appMenus] in the platform's menu bar; must sit below the Navigator, as
/// its items open their pages from here. The last mounted answers: a restart
/// builds the next before it takes this one down.
class AppMenuSync extends ConsumerStatefulWidget {
  const AppMenuSync({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<AppMenuSync> createState() => _AppMenuSyncState();
}

class _AppMenuSyncState extends ConsumerState<AppMenuSync> {
  static _AppMenuSyncState? _answering;
  late final AppMenus _menus = ref.read(appMenusProvider);

  @override
  void initState() {
    super.initState();
    _answering = this;
    _menus.onPicked = _picked;
    UiHold.heldListenable.addListener(_holdChanged);
  }

  @override
  void dispose() {
    UiHold.heldListenable.removeListener(_holdChanged);
    if (identical(_answering, this)) {
      _answering = null;
      _menus.onPicked = null;
    }
    super.dispose();
  }

  void _holdChanged() {
    if (mounted) setState(() {});
  }

  void _picked(AppItem item) {
    if (mounted) Commands.read(context, ref).run(item);
  }

  @override
  Widget build(BuildContext context) {
    final menus = _menus;
    if (menus.available && identical(_answering, this)) {
      final commands = Commands.watch(context, ref);
      menus.show(
        appMenus,
        menuTitle: (menu) => menu.title.said(context.tr),
        title: commands.label,
        enabled: (item) => commands.availability(item).isAvailable,
      );
    }
    return widget.child;
  }
}

/// Runs the item [event]'s keys make; true where the key goes no further —
/// it ran, or something holding the app swallowed it.
bool runKey(KeyEvent event, WidgetRef ref, Commands Function() commands) {
  if (event is! KeyDownEvent) return false;
  final item = appItemOf(event);
  if (item == null) return false;
  // What holds the app can hand the keyboard to a widget under it, so only
  // the app's own shortcuts are swallowed while it does.
  if (UiHold.held) return true;
  if (ref.read(appMenusProvider).available && inAppMenus(item)) return false;
  return commands().run(item).isAvailable;
}
