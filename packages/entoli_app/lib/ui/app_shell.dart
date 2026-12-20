import "package:flutter/material.dart";
import "package:flutter/services.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "settings/settings_sync_choice.dart" show SettingsSyncPrompt;
import "settings/welcome_page.dart" show openFirstRun;
import "chat/chat_page.dart";
import "cephalon/cephalon_bar.dart";
import "../app/cephalon/drive_style.dart" show runningCephalonProvider;
import "app_command.dart";
import "app_menu.dart";
import "command_intents.dart";
import "commands.dart";
import "sidebar/sidebar.dart";
import "selection.dart";
import "package:entoli_core/view/widgets/side_panel_frame.dart";

/// The sidebar and the chat pane, in a [SidePanelFrame]: beside each other
/// where the window is wide and the sidebar is shown, the sidebar a drawer
/// where it is narrow.
class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key});

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  /// The pane's commands for an action from outside — Shortcuts — which has
  /// no context of its own to run one in.
  late final CommandScope _scope = ref.read(commandScopeProvider);

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_key);
    _scope.attach(_commands);
    // A first launch's setup and tour, over the shell once it is up.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) openFirstRun(context, ref);
    });
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_key);
    _scope.detach(_commands);
    super.dispose();
  }

  Commands _commands() => Commands.read(context, ref);

  /// The [AppItem]s' keys. A handler rather than a `Shortcuts` widget:
  /// those hear a key only while focus is below them, and with nothing in the
  /// shell focused it is the route's scope, which is above. Where the menu
  /// bar holds the same keys, it alone runs them.
  bool _key(KeyEvent event) => runKey(event, ref, _commands);

  @override
  Widget build(BuildContext context) => AppMenuSync(
    // The window is Cephalon's bar while it runs, sidebar and all.
    child: switch (ref.watch(runningCephalonProvider)) {
      final seated? => CephalonBar(seated: seated),
      _ => _shell(),
    },
  );

  Widget _shell() => SettingsSyncPrompt(
    child: SidePanelFrame(
      panel: const Sidebar(),
      panelWidth: sidebarWidth,
      shown: ref.watch(sidebarShownProvider),
      onShow: () => ref.read(sidebarShownProvider.notifier).set(true),
      child: const ChatPage(),
    ),
  );
}
