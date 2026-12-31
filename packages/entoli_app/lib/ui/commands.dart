import "dart:async";

import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_riverpod/misc.dart" show ProviderListenable;
import "package:entoli_core/model/availability.dart";
import "package:entoli_core/model/builtin_project.dart";
import "package:entoli_core/model/l10n/translation.dart" show Phrase;
import "package:entoli_core/model/project.dart";
import "package:entoli_core/view/chat/plan_page.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/ui_hold.dart" show UiHold;

import "../core/l10n/translation.dart";
import "app_command.dart";
import "../app/chat_session.dart";
import "../app/devices/chat.dart";
import "../app/devices/project.dart";
import "../app/new_chat_session.dart" show newChatDraftProvider;
import "chat/chat_settings_page.dart";
import "chat_actions.dart";
import "marketplace/marketplace_page.dart";
import "project_actions.dart";
import "selection.dart";
import "settings/settings_category.dart";
import "voice/voice_dock.dart";
import "sidebar/project_palette.dart";

/// What each [AppItem] does, and whether it can now, from [context], the chat
/// pane's below the Navigator: [Commands.watch] for a build, [Commands.read]
/// for a key or click.
class Commands {
  Commands._(
    this.context,
    this.ref, {
    required this.project,
    required this.chatId,
    required this.facts,
  });

  factory Commands.watch(BuildContext context, WidgetRef ref) =>
      Commands._of(context, ref, ref.watch);

  factory Commands.read(BuildContext context, WidgetRef ref) =>
      Commands._of(context, ref, ref.read);

  factory Commands._of(
    BuildContext context,
    WidgetRef ref,
    T Function<T>(ProviderListenable<T>) get,
  ) {
    final id = get(selectedChatIdProvider);
    final chat = id == null ? null : get(deviceChatProvider(id));
    // A mirror's state is its home device's, and so is everything done to it;
    // only the two facts a menu draws are read, not the whole state.
    final open = chat == null || !chat.runsHere
        ? null
        : get(
            chatViewProvider(chat.id).select(
              (s) => s.chat == null
                  ? null
                  : (pinned: s.chat!.state.pinned, running: s.isRunning),
            ),
          );
    final project = get(selectedProjectProvider);
    final pages = get(projectProvider(project));
    return Commands._(
      context,
      ref,
      project: project,
      chatId: open == null ? null : id,
      facts: (
        front: ModalRoute.isCurrentOf(context) ?? true,
        chatShown: id != null,
        chatOpen: open != null,
        livesElsewhere: chat != null && !chat.livesHere,
        // With no chat open, where the new-chat screen says the chat goes:
        // the menus ask where it runs, not which copy the sidebar shows.
        voiceElsewhere: chat != null
            ? !chat.livesHere
            : get(
                newChatDraftProvider.select(
                  (draft) => draft?.place.device != null,
                ),
              ),
        pinned: open?.pinned ?? false,
        running: open?.running ?? false,
        sidebarShown: get(sidebarShownProvider),
        hasWorkspace: pages.hasWorkspace,
        hasMemories: get(pages.hasMemories),
        hasSettings: pages.hasSettings,
      ),
    );
  }

  final BuildContext context;
  final WidgetRef ref;

  final ProjectRef project;

  /// The open chat, where it is one of this device's and has been read.
  final String? chatId;

  /// What the menus are greyed and labelled by.
  final AppFacts facts;

  static final _held = Unavailable(
    Phrase((tr) => tr.shell.somethingIsOpenOverTheApp),
  );

  Availability availability(AppItem item) =>
      UiHold.held ? _held : availabilityOf(item, facts);

  /// [item]'s title, saying which way a toggle goes.
  String label(AppItem item) => titleOf(item, facts).said(context.tr);

  Availability run(AppItem item) {
    final availability = this.availability(item);
    if (availability.isAvailable) {
      unawaited(switch (item) {
        final AppAction action => _act(action),
        final Destination to => _go(to),
      });
    }
    return availability;
  }

  /// Exhaustive: a new action does not compile until it runs here.
  Future<void> _act(AppAction action) async {
    final chatId = this.chatId;
    switch (action) {
      case AppAction.newChat:
        openNewChatIn(context, ref, null);
      case AppAction.newAnonymousChat:
        openNewChatIn(context, ref, AnonymousProject().dir);
      case AppAction.newOmadaChat:
        openNewChatIn(context, ref, omadaBaseProject);
      case AppAction.pinChat ||
          AppAction.renameChat ||
          AppAction.moveChat ||
          AppAction.shareChat ||
          AppAction.deleteChat:
        // Read as it is now: what the menu was drawn from is two facts of it.
        final chat = ref.read(chatViewProvider(chatId!)).chat!.state;
        await runOnChat(context, ref, chat, action);
      case AppAction.findInChat:
        // Any chat on screen, a paired device's included: finding reads it.
        final shown = ref.read(selectedChatIdProvider);
        if (shown != null) ref.read(chatSessionProvider(shown)).find.openFind();
      case AppAction.stopTurn:
        final chat = ref.read(deviceChatProvider(chatId!));
        await ref.read(chat.driver)?.abort();
    }
  }

  /// Exhaustive: a new destination does not compile until it is reached.
  Future<void> _go(Destination to) async {
    final chatId = this.chatId;
    switch (to) {
      case Destination.about:
        _settings(SettingsCategory.about);
      case Destination.settings:
        _settings(null);
      case Destination.backUp:
        _settings(SettingsCategory.data);
      case Destination.welcome:
        _settings(SettingsCategory.welcome);
      case Destination.keyboardShortcuts:
        _settings(SettingsCategory.shortcuts);
      case Destination.marketplace:
        openMarketplace(context);
      case Destination.switchProject:
        await showProjectPalette(context, ref);
      case Destination.toggleSidebar:
        ref.read(sidebarShownProvider.notifier).toggle();
      case Destination.chatSettings:
        openChatSettings(context, chatId!);
      case Destination.showPlan:
        openPlan(context, chatId!);
      // Into the open chat, or a new one where none is open: the new-chat
      // screen's button.
      case Destination.voiceMode:
        await (chatId == null
            ? startVoiceChat(context, ref)
            : openVoice(context, ref, chatId));
      case Destination.projectWorkspace:
        openProjectWorkspace(context, ref, project);
      case Destination.projectMemories:
        openProjectMemories(context, project);
      case Destination.projectSettings:
        openProjectSettings(context, project);
    }
  }

  /// Settings, at [category] — in place of a Settings already on top rather
  /// than a second one over it.
  void _settings(SettingsCategory? category) {
    Navigator.of(
      context,
    ).popUntil((route) => route.settings.name != settingsRoute);
    unawaited(openSettings(context, category: category));
  }
}
