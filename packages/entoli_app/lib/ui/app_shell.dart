import "package:flutter/material.dart";
import "package:flutter/services.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "settings/settings_sync_choice.dart" show SettingsSyncPrompt;
import "settings/welcome_page.dart" show openFirstRun;
import "chat/chat_page.dart";
import "app_command.dart";
import "app_menu.dart";
import "command_intents.dart";
import "commands.dart";
import "sidebar/sidebar.dart";
import "selection.dart";
import "update_indicator.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/notice.dart" show say;
import "package:entoli_core/view/widgets/side_panel_frame.dart";

import "../app/sidebar/sidebar_provider.dart" show sidebarDataProvider;
import "../providers.dart" show launchFailuresProvider;

class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key});

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  /// The pane's commands for an action from outside, which has no context of
  /// its own.
  late final CommandScope _scope = ref.read(commandScopeProvider);

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_key);
    _scope.attach(_commands);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      for (final failure in ref.read(launchFailuresProvider)) {
        say(context, failure.said(context.tr));
      }
      openFirstRun(context, ref);
    });
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_key);
    _scope.detach(_commands);
    super.dispose();
  }

  Commands _commands() => Commands.read(context, ref);

  /// The [AppItem]s' keys as a handler; a `Shortcuts` widget misses keys when
  /// nothing in the shell has focus.
  bool _key(KeyEvent event) => runKey(event, ref, _commands);

  @override
  Widget build(BuildContext context) => UpdateIndicator(
    child: AppMenuSync(
      child: SettingsSyncPrompt(
        child: SidePanelFrame(
          panel: Sidebar(data: ref.watch(sidebarDataProvider)),
          panelWidth: sidebarWidth,
          shown: ref.watch(sidebarShownProvider),
          onShow: () => ref.read(sidebarShownProvider.notifier).set(true),
          child: const ChatPage(),
        ),
      ),
    ),
  );
}
