/// What the app has open — which project, which chat in it — and the
/// actions that change either: the core's state, which every page reads.
library;

import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/chat_intents.dart" show ChatPresenter;
import "package:entoli_core/model/chat_meta.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/project.dart";

import "../providers.dart";
import "open_chats.dart";

/// **Null is a screen rather than a chat to be made**: nothing is written until
/// there is something to say — see "Nothing selected is a new chat".
class SelectedChatId extends Notifier<String?> {
  @override
  String? build() {
    listenSelf((_, id) => ref.read(openChatsProvider).selected(id));
    return null;
  }

  void select(String? id) => state = id;

  /// [chat] in the pane, into its project first — [at] for a paired
  /// device's: the sidebar lists one project, and a chat it does not list
  /// would be open with nothing saying so.
  void reveal(ChatState chat, {ProjectRef? at}) {
    ref
        .read(selectedProjectProvider.notifier)
        .select(at ?? localProject(chat.project));
    state = chat.id;
  }

  /// **The one place a chat is created from the UI** — a method here rather
  /// than a function beside the widgets because not every caller has a
  /// `WidgetRef`.
  ///
  /// [meta] is the settings it should run its first turn under, for a screen
  /// that offered them before there was a chat to write them on; null is a
  /// chat that could not be made, which is already logged.
  ///
  /// With [select] off it is the caller's to select, once it is ready to be
  /// asked about the chat on screen.
  Future<String?> create(
    ProjectRef at, {
    ChatMeta? meta,
    bool select = true,
  }) async {
    try {
      // A paired device's project is not a directory here: `Project.startChat`
      // starts a chat there.
      if (at.device != null) {
        throw StateError("${at.project} is on ${at.device}");
      }
      final chat = await ref
          .read(chatRepositoryProvider)
          .createChat(project: at.project, meta: meta);
      if (select) state = chat.state.id;
      ref.invalidate(chatListProvider);
      return chat.state.id;
    } catch (e) {
      logFailure("chat", "could not start a chat", e);
      return null;
    }
  }
}

final selectedChatIdProvider = NotifierProvider<SelectedChatId, String?>(
  SelectedChatId.new,
);

/// Text an `entoli://new` link put in the new-chat composer, unsent: the
/// screen takes it and clears it.
class NewChatPrompt extends Notifier<String?> {
  @override
  String? build() => null;

  void set(String? prompt) => state = prompt;
}

final newChatPromptProvider = NotifierProvider<NewChatPrompt, String?>(
  NewChatPrompt.new,
);

/// Which project the sidebar is showing, on whichever device, and where a new
/// chat goes.
class SelectedProject extends Notifier<ProjectRef> {
  @override
  ProjectRef build() => localProject(null);

  void select(ProjectRef project) {
    // A pick is signalled beside the value, since picking the project already
    // selected leaves the value where it is, and the new-chat screen's place
    // reads the selection as it stands when told.
    state = project;
    ref.read(projectPicksProvider.notifier).pick();
  }

  /// A chat of the one being left is not in the list any more, so keeping it
  /// selected would leave the pane showing something the sidebar denies — and
  /// dropping it is also what starts a chat in the project just picked.
  void switchTo(ProjectRef project) {
    select(project);
    ref.read(selectedChatIdProvider.notifier).select(null);
  }
}

final selectedProjectProvider = NotifierProvider<SelectedProject, ProjectRef>(
  SelectedProject.new,
);

/// Counts every pick of a project, the one already selected included, so a
/// reader follows picks where the selection's value alone would not say one
/// happened.
class ProjectPicks extends Notifier<int> {
  @override
  int build() => 0;

  void pick() => state++;
}

final projectPicksProvider = NotifierProvider<ProjectPicks, int>(
  ProjectPicks.new,
);

/// Whether the sidebar is docked beside the chat pane where the window is wide
/// enough for it — the user's choice, which a narrow window does not change:
/// there the sidebar is a drawer whichever this says. See `SidePanelFrame`.
class SidebarShown extends Notifier<bool> {
  @override
  bool build() => true;

  void set(bool shown) => state = shown;

  void toggle() => state = !state;
}

final sidebarShownProvider = NotifierProvider<SidebarShown, bool>(
  SidebarShown.new,
);

/// A chat put on screen from outside the window — Shortcuts — where there
/// is no drawer to close: its project in the sidebar, and it in the pane.
class SelectionChatPresenter implements ChatPresenter {
  SelectionChatPresenter(this._ref);

  final Ref _ref;

  @override
  void show(ChatState chat) =>
      _ref.read(selectedChatIdProvider.notifier).reveal(chat);
}
