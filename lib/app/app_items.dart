import "package:entoli_core/model/availability.dart";
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/menu_bar.dart";

import "../core/l10n/translation.dart";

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
  newChat(key: AppKey("n")),
  newAnonymousChat(key: AppKey("n", shift: true)),
  newOmadaChat(key: AppKey("n", alt: true)),
  pinChat(key: AppKey("p", shift: true)),
  renameChat,
  moveChat,
  shareChat,
  deleteChat,
  stopTurn(key: AppKey("."));

  const AppAction({this.key});

  @override
  String get id => name;
  @override
  Phrase get title => Phrase(
    (tr) => switch (this) {
      AppAction.newChat => tr.shell.newChat,
      AppAction.newAnonymousChat => tr.shell.newAnonymousChat,
      AppAction.newOmadaChat => tr.shell.newOmadaChat,
      AppAction.pinChat => tr.shell.pinChat,
      AppAction.renameChat => tr.shell.renameChat,
      AppAction.moveChat => tr.shell.moveChatToProject,
      AppAction.shareChat => tr.shell.shareChat,
      AppAction.deleteChat => tr.shell.deleteChat,
      AppAction.stopTurn => tr.shell.stopTurn,
    },
  );
  @override
  final AppKey? key;
  @override
  bool get anywhere => false;
}

/// Where the app can be taken, each reached by an exhaustive switch in
/// `Commands`, so a new one does not compile until it is.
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
      Destination.about => tr.shell.aboutEntoli,
      Destination.settings => tr.shell.settings,
      Destination.marketplace => tr.shell.marketplaceItem,
      Destination.backUp => tr.shell.backUp,
      Destination.welcome => tr.shell.welcomeTour,
      Destination.keyboardShortcuts => tr.shell.keyboardShortcuts,
      Destination.switchProject => tr.shell.switchProjectItem,
      Destination.toggleSidebar => tr.shell.toggleSidebar,
      Destination.chatSettings => tr.shell.chatSettings,
      Destination.showPlan => tr.shell.showPlan,
      Destination.voiceMode => tr.shell.voiceMode,
      Destination.projectWorkspace => tr.model.workspace,
      Destination.projectMemories => tr.shell.memories,
      Destination.projectSettings => tr.shell.projectSettingsItem,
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
    return Unavailable(Phrase((tr) => tr.shell.aPageIsOpenOver));
  }
  if (facts.mirrored) {
    if (onMirror(item) case final Unavailable why) return why;
  }
  Availability needs(bool ok, Phrase why) =>
      ok ? const Available() : Unavailable(why);
  final noChat = Phrase((tr) => tr.shell.noChatIsOpen);
  return switch (item) {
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
    _ => const Available(),
  };
}

/// What of [item] a paired device's chat cannot have here: its projects and
/// its files are its home device's. The row menu, the settings page and the
/// commands themselves ask this too.
Availability onMirror(AppItem item) => switch (item) {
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

/// One menu of the bar: its items in groups.
class AppMenu {
  const AppMenu(this.title, this.role, this.groups);

  final Phrase title;
  final MenuBarRole role;
  final List<List<AppItem>> groups;
}

/// The menu bar, as data. The app's
/// menu is titled with the app's name by the platform whatever this says.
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
