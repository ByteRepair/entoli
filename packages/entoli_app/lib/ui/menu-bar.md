# The menu bar

**The menu bar is a module of its own.** On Apple's platforms it belongs to the
app rather than to a window. `appMenus`
(`packages/entoli_app/lib/app/app_items.dart`) is its layout as data: menus of
groups of items, and the platform's own after them (Hide, Quit, Full Screen —
macOS's alone), and the layout says only each menu's role: the app menu, File,
View and Help take the app's items into the platform's own, and an `own` menu is
one of the app's. It is a port, `AppMenus`
(`packages/entoli_app/lib/app/app_menus.dart`), bound in `main` as
`HostAppMenus` on the two Apples — the items titled, greyed and handed to the
core's `MenuBarHost`, which `entoli_menu` draws (see
`packages/entoli_menu/lib/AGENTS.md`) — and absent everywhere else. Before the
app is up nothing is sent, so the welcome tour has no app items to reach past it
by.

`AppMenuSync` (`app_menu.dart`), mounted in `AppShell` below the Navigator,
shows the layout as the app stands and runs a pick through `Commands`. **The
menu holds the keys of every item in it**, as its own key equivalents, and
`runKey` — the app's one key handler — stands down for those wherever there
is a menu bar, so no key runs twice. Elsewhere Flutter's handler has every
key. `menuBarAlwaysShown` says where the bar is always on screen,
which is what takes the sidebar's Marketplace and Settings off it.

The sidebar can be hidden (`sidebarShownProvider`, the View menu, Ctrl+Alt+S).
`AppShell` lays it out in a `SidePanelFrame` (see "The side panel frame" in
`packages/entoli_core/lib/view/widgets/AGENTS.md`),
which the setting is the `shown` of: hidden, the chat pane takes the window and
its bar has a button that brings the sidebar back, so it is in reach on a
platform with no menus too. A narrow window has the sidebar as a drawer
whatever the setting says.
