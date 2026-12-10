import "package:entoli_core/model/availability.dart";
import "package:entoli_core/model/l10n/phrases.dart";
import "package:entoli_core/model/menu_bar.dart";

import "../core/l10n/phrases.dart";

/// A key as the menus and the key handlers take it: the chord key (Cmd on
/// Apple's platforms, Ctrl elsewhere) plus [char], with Shift and Alt
/// (Option) as given. [char] is what the key types, lower case.
class AppKey {
  const AppKey(this.char, {this.shift = false, this.alt = false});

  final String char;
  final bool shift;
  final bool alt;
}

/// Everything the app can be told to do by name, wherever it is told: a key,
/// the menu bar, Shortcuts. An [AppAction], which changes what happens, or a
/// [Destination], which changes what is on screen. The name is the id, so it
/// is never renamed.
sealed class AppItem {
  /// The enum's name: what Shortcuts and the menu bar know it by.
  String get id;
  Phrase get title;
  AppKey? get key;

  /// Runs with a page pushed over the chat pane. The rest would act on a pane
  /// nobody can see.
  bool get anywhere;
}

/// What changes what happens. Where one needs an answer first (a name, a
/// project, a confirmation), it is asked before the action runs.
enum AppAction implements AppItem {
  newChat(ShellPhrase.newChat, key: AppKey("n")),
  newAnonymousChat(ShellPhrase.newAnonymousChat, key: AppKey("n", shift: true)),
  newOmadaChat(ShellPhrase.newOmadaChat, key: AppKey("n", alt: true)),
  pinChat(ShellPhrase.pinChat, key: AppKey("p", shift: true)),
  renameChat(ShellPhrase.renameChat),
  moveChat(ShellPhrase.moveChatToProject),
  shareChat(ShellPhrase.shareChat),
  deleteChat(ShellPhrase.deleteChat),
  stopTurn(ShellPhrase.stopTurn, key: AppKey("."));

  const AppAction(this.title, {this.key});

  @override
  String get id => name;
  @override
  final Phrase title;
  @override
  final AppKey? key;
  @override
  bool get anywhere => false;
}

/// Where the app can be taken, each reached by an exhaustive switch in
/// `Commands`, so a new one does not compile until it is.
enum Destination implements AppItem {
  about(ShellPhrase.aboutEntoli, anywhere: true),
  settings(ShellPhrase.settings, key: AppKey(","), anywhere: true),
  marketplace(ShellPhrase.marketplaceItem, anywhere: true),
  backUp(ShellPhrase.backUp, anywhere: true),
  welcome(ShellPhrase.welcomeTour, anywhere: true),
  keyboardShortcuts(ShellPhrase.keyboardShortcuts, anywhere: true),
  switchProject(ShellPhrase.switchProjectItem, key: AppKey("k")),
  toggleSidebar(ShellPhrase.toggleSidebar, key: AppKey("s", alt: true)),
  chatSettings(ShellPhrase.chatSettings),
  showPlan(ShellPhrase.showPlan),
  voiceMode(ShellPhrase.voiceMode),
  projectWorkspace(ModelPhrase.workspace),
  projectMemories(ShellPhrase.memories),
  projectSettings(ShellPhrase.projectSettingsItem);

  const Destination(this.title, {this.key, this.anywhere = false});

  @override
  String get id => name;
  @override
  final Phrase title;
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
  Destination.voiceMode,
  AppAction.stopTurn,
  Destination.projectWorkspace,
  Destination.projectMemories,
  Destination.projectSettings,
];

/// The facts an item's availability and title are read from.
typedef AppFacts = ({
  bool front,
  bool chatOpen,

  /// The chat on screen is a paired device's.
  bool mirrored,
  bool pinned,
  bool running,
  bool sidebarShown,
  bool hasWorkspace,
  bool hasMemories,
  bool hasSettings,
});

/// Whether [item] can run now, and why not where it cannot: the one answer
/// the keys, the menus and Shortcuts all ask.
Availability availabilityOf(AppItem item, AppFacts facts) {
  if (!item.anywhere && !facts.front) {
    return const Unavailable(ShellPhrase.aPageIsOpenOver);
  }
  if (facts.mirrored) {
    if (onMirror(item) case final Unavailable why) return why;
  }
  Availability needs(bool ok, Phrase why) =>
      ok ? const Available() : Unavailable(why);
  const noChat = ShellPhrase.noChatIsOpen;
  return switch (item) {
    AppAction.pinChat ||
    AppAction.renameChat ||
    AppAction.moveChat ||
    AppAction.shareChat ||
    AppAction.deleteChat ||
    Destination.chatSettings ||
    // The page says where a chat has none.
    Destination.showPlan => needs(facts.chatOpen, noChat),
    AppAction.stopTurn => needs(facts.running, ShellPhrase.noTurnIsRunning),
    Destination.projectWorkspace => needs(
      facts.hasWorkspace,
      ShellPhrase.thisProjectHasNoWorkspace,
    ),
    Destination.projectMemories => needs(
      facts.hasMemories,
      ShellPhrase.thisProjectKeepsNoMemories,
    ),
    Destination.projectSettings => needs(
      facts.hasSettings,
      ShellPhrase.thisProjectHasNoSettings,
    ),
    _ => const Available(),
  };
}

/// What of [item] a paired device's chat cannot have here: its projects and
/// its files are its home device's. The row menu, the settings page and the
/// commands themselves ask this too.
Availability onMirror(AppItem item) => switch (item) {
  AppAction.moveChat => const Unavailable(
    ShellPhrase.aPairedDevicesChatIsMoved,
  ),
  AppAction.shareChat => const Unavailable(
    ShellPhrase.aPairedDevicesChatIsShared,
  ),
  _ => const Available(),
};

/// [item]'s title, saying which way a toggle goes.
Phrase titleOf(AppItem item, AppFacts facts) => switch (item) {
  AppAction.pinChat when facts.pinned => ShellPhrase.unpinChat,
  Destination.toggleSidebar =>
    facts.sidebarShown ? ShellPhrase.hideSidebar : ShellPhrase.showSidebar,
  _ => item.title,
};

/// One menu of the bar: its items in groups.
class AppMenu {
  const AppMenu(this.title, this.role, this.groups);

  final Phrase title;
  final MenuBarRole role;
  final List<List<AppItem>> groups;
}

/// The menu bar, as data. The app's
/// menu is titled with the app's name by the platform whatever this says.
const List<AppMenu> appMenus = [
  AppMenu(Verbatim("Entoli"), MenuBarRole.app, [
    [Destination.about],
    [Destination.settings, Destination.marketplace],
  ]),
  AppMenu(ShellPhrase.file, MenuBarRole.file, [
    [AppAction.newChat, AppAction.newAnonymousChat, AppAction.newOmadaChat],
    [Destination.switchProject],
    [Destination.backUp],
  ]),
  AppMenu(ShellPhrase.chat, MenuBarRole.own, [
    [
      AppAction.pinChat,
      AppAction.renameChat,
      AppAction.moveChat,
      AppAction.shareChat,
    ],
    [
      Destination.chatSettings,
      Destination.showPlan,
      Destination.voiceMode,
      AppAction.stopTurn,
    ],
    [AppAction.deleteChat],
  ]),
  AppMenu(ShellPhrase.project, MenuBarRole.own, [
    [
      Destination.projectWorkspace,
      Destination.projectMemories,
      Destination.projectSettings,
    ],
  ]),
  AppMenu(ShellPhrase.view, MenuBarRole.view, [
    [Destination.toggleSidebar],
  ]),
  AppMenu(ShellPhrase.help, MenuBarRole.help, [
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
