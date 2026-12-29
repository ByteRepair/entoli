import "package:entoli_core/model/availability.dart";
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/menu_bar.dart";

import "../core/l10n/translation.dart";

/// A chord key (Cmd on Apple's platforms, Ctrl elsewhere) plus [char], with
/// Shift and Alt (Option) as given. [char] is what the key types, lower case.
class AppKey {
  const AppKey(this.char, {this.shift = false, this.alt = false});

  final String char;
  final bool shift;
  final bool alt;
}

/// Everything the app can be told to do by name, wherever it is told: a key,
/// the menu bar, Shortcuts. The name is the id, so it is never renamed.
sealed class AppItem {
  String get id;
  Phrase get title;
  AppKey? get key;

  /// Runs with a page pushed over the chat pane.
  bool get anywhere;
}

/// What changes what happens. Where one needs an answer first (a name, a
/// project, a confirmation), it is asked before the action runs.
enum AppAction implements AppItem {
  newChat(key: AppKey("n")),
  newAnonymousChat(key: AppKey("n", shift: true)),
  newOmadaChat(key: AppKey("n", alt: true)),
  pinChat(key: AppKey("p", shift: true)),
  renameChat,
  moveChat,
  shareChat,
  findInChat(key: AppKey("f")),
  deleteChat,
  stopTurn(key: AppKey("."));

  const AppAction({this.key});

  @override
  String get id => name;
  @override
  Phrase get title => Phrase(
    (tr) => switch (this) {
      newChat => tr.shell.newChat,
      newAnonymousChat => tr.shell.newAnonymousChat,
      newOmadaChat => tr.shell.newOmadaChat,
      pinChat => tr.shell.pinChat,
      renameChat => tr.shell.renameChat,
      moveChat => tr.shell.moveChatToProject,
      shareChat => tr.shell.shareChat,
      findInChat => tr.shell.findInChat,
      deleteChat => tr.shell.deleteChat,
      stopTurn => tr.shell.stopTurn,
    },
  );
  @override
  final AppKey? key;
  @override
  bool get anywhere => false;
}

/// Where the app can be taken, each reached by an exhaustive switch in
/// `Commands`.
enum Destination implements AppItem {
  about(anywhere: true),
  settings(key: AppKey(","), anywhere: true),
  marketplace(anywhere: true),
  backUp(anywhere: true),
  welcome(anywhere: true),
  keyboardShortcuts(anywhere: true),
  switchProject(key: AppKey("k")),
  toggleSidebar(key: AppKey("s", alt: true)),
  chatSettings,
  showPlan,
  voiceMode,
  projectWorkspace,
  projectMemories,
  projectSettings;

  const Destination({this.key, this.anywhere = false});

  @override
  String get id => name;
  @override
  Phrase get title => Phrase(
    (tr) => switch (this) {
      about => tr.shell.aboutEntoli,
      settings => tr.shell.settings,
      marketplace => tr.shell.marketplaceItem,
      backUp => tr.shell.backUp,
      welcome => tr.shell.welcomeTour,
      keyboardShortcuts => tr.shell.keyboardShortcuts,
      switchProject => tr.shell.switchProjectItem,
      toggleSidebar => tr.shell.toggleSidebar,
      chatSettings => tr.shell.chatSettings,
      showPlan => tr.shell.showPlan,
      voiceMode => tr.shell.voiceMode,
      projectWorkspace => tr.model.workspace,
      projectMemories => tr.shell.memories,
      projectSettings => tr.shell.projectSettingsItem,
    },
  );
  @override
  final AppKey? key;
  @override
  final bool anywhere;
}

/// Every item, in the order Settings > Shortcuts and Shortcuts list them.
const List<AppItem> appItems = [
  Destination.about,
  Destination.settings,
  Destination.marketplace,
  Destination.backUp,
  Destination.welcome,
  Destination.keyboardShortcuts,
  AppAction.newChat,
  AppAction.newAnonymousChat,
  AppAction.newOmadaChat,
  Destination.switchProject,
  Destination.toggleSidebar,
  AppAction.pinChat,
  AppAction.renameChat,
  AppAction.moveChat,
  AppAction.shareChat,
  AppAction.deleteChat,
  Destination.chatSettings,
  Destination.showPlan,
  AppAction.findInChat,
  Destination.voiceMode,
  AppAction.stopTurn,
  Destination.projectWorkspace,
  Destination.projectMemories,
  Destination.projectSettings,
];

/// The facts an item's availability and title are read from.
typedef AppFacts = ({
  bool front,

  /// A chat is on screen — a paired device's included, which [chatOpen]
  /// excludes until its state has been read here.
  bool chatShown,
  bool chatOpen,

  /// The chat on screen, or the one the new-chat screen would make, is a
  /// paired device's.
  bool livesElsewhere,

  /// Voice mode would run on a paired device: the open chat's home device, or
  /// where the new-chat screen would make the chat.
  bool voiceElsewhere,
  bool pinned,
  bool running,
  bool sidebarShown,
  bool hasWorkspace,
  bool hasMemories,
  bool hasSettings,
});

/// Whether [item] can run now, and why not where it cannot.
Availability availabilityOf(AppItem item, AppFacts facts) {
  if (!item.anywhere && !facts.front) {
    return Unavailable(Phrase((tr) => tr.shell.aPageIsOpenOver));
  }
  if (facts.livesElsewhere) {
    if (onPairedChat(item) case final Unavailable why) return why;
  }
  Availability needs(bool ok, Phrase why) =>
      ok ? const Available() : Unavailable(why);
  final noChat = Phrase((tr) => tr.shell.noChatIsOpen);
  return switch (item) {
    // Reading what is on screen, so a paired device's chat has it here.
    AppAction.findInChat => needs(facts.chatShown, noChat),
    AppAction.pinChat ||
    AppAction.renameChat ||
    AppAction.moveChat ||
    AppAction.shareChat ||
    AppAction.deleteChat ||
    Destination.chatSettings ||
    // The page says where a chat has none.
    Destination.showPlan => needs(facts.chatOpen, noChat),
    AppAction.stopTurn => needs(
      facts.running,
      Phrase((tr) => tr.shell.noTurnIsRunning),
    ),
    Destination.projectWorkspace => needs(
      facts.hasWorkspace,
      Phrase((tr) => tr.shell.thisProjectHasNoWorkspace),
    ),
    Destination.projectMemories => needs(
      facts.hasMemories,
      Phrase((tr) => tr.shell.thisProjectKeepsNoMemories),
    ),
    Destination.projectSettings => needs(
      facts.hasSettings,
      Phrase((tr) => tr.shell.thisProjectHasNoSettings),
    ),
    Destination.voiceMode => needs(
      !facts.voiceElsewhere,
      Phrase((tr) => tr.shell.voiceModeRunsOnTheChatsDevice),
    ),
    _ => const Available(),
  };
}

/// What of [item] a paired device's chat cannot have here: its projects and
/// its files are its home device's.
Availability onPairedChat(AppItem item) => switch (item) {
  AppAction.moveChat => Unavailable(
    Phrase((tr) => tr.shell.aPairedDevicesChatIsMoved),
  ),
  AppAction.shareChat => Unavailable(
    Phrase((tr) => tr.shell.aPairedDevicesChatIsShared),
  ),
  _ => const Available(),
};

/// [item]'s title, saying which way a toggle goes.
Phrase titleOf(AppItem item, AppFacts facts) => switch (item) {
  AppAction.pinChat when facts.pinned => Phrase((tr) => tr.shell.unpinChat),
  Destination.toggleSidebar =>
    facts.sidebarShown
        ? Phrase((tr) => tr.shell.hideSidebar)
        : Phrase((tr) => tr.shell.showSidebar),
  _ => item.title,
};

class AppMenu {
  const AppMenu(this.title, this.role, this.groups);

  final Phrase title;
  final MenuBarRole role;
  final List<List<AppItem>> groups;
}

/// The menu bar, as data. The app's menu is titled with the app's name by the
/// platform whatever this says.
final List<AppMenu> appMenus = [
  AppMenu(Verbatim("Entoli"), MenuBarRole.app, [
    [Destination.about],
    [Destination.settings, Destination.marketplace],
  ]),
  AppMenu(Phrase((tr) => tr.shell.file), MenuBarRole.file, [
    [AppAction.newChat, AppAction.newAnonymousChat, AppAction.newOmadaChat],
    [Destination.switchProject],
    [Destination.backUp],
  ]),
  AppMenu(Phrase((tr) => tr.shell.chat), MenuBarRole.own, [
    [
      AppAction.pinChat,
      AppAction.renameChat,
      AppAction.moveChat,
      AppAction.shareChat,
    ],
    [
      Destination.chatSettings,
      Destination.showPlan,
      AppAction.findInChat,
      Destination.voiceMode,
      AppAction.stopTurn,
    ],
    [AppAction.deleteChat],
  ]),
  AppMenu(Phrase((tr) => tr.shell.project), MenuBarRole.own, [
    [
      Destination.projectWorkspace,
      Destination.projectMemories,
      Destination.projectSettings,
    ],
  ]),
  AppMenu(Phrase((tr) => tr.shell.view), MenuBarRole.view, [
    [Destination.toggleSidebar],
  ]),
  AppMenu(Phrase((tr) => tr.shell.help), MenuBarRole.help, [
    [Destination.welcome, Destination.keyboardShortcuts],
  ]),
];

/// Whether [item] is in [appMenus], whose keys the menu bar holds where
/// there is one.
bool inAppMenus(AppItem item) =>
    appMenus.any((menu) => menu.groups.any((group) => group.contains(item)));

/// The item named [name], for an id from outside.
AppItem? appItemNamed(String name) =>
    appItems.where((item) => item.id == name).firstOrNull;
