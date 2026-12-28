# The look of the app, and the keyboard

## Opening a link

`PlatformLinkOpener` — why it is here rather than under `core/platform/`, the
artifact server, the web view and the launcher it is handed, and a mirrored
chat's artifacts — is in `link-opener.md` beside this file.

## Links into Entoli

Every `entoli://` form and an opened `.entoli_chat` — what each means, and how
each platform hands one over — is in `incoming-links.md` beside this file.

## The theme

**The app has one look, Morning Edition, and these are its rules.** It was
picked from eight candidates drawn side by side on a design canvas: the
newspaper of the artifact stylesheet, made sleek rather than printed. A change
to anything the user sees follows these rules. A change that needs to break
one changes the rule here first.

1. **Desk and paper, two depths and no third.** What navigates — the sidebar,
   settings' categories, a drawer, the bar over a docked panel — lies on the
   desk, `Edition.desk`. What is read or worked in lies on paper,
   `colorScheme.surface`. In a wide window the page is a sheet raised off the
   desk: a 10 px margin, `Corners.sheet` and `Edition.shadow`, drawn once by
   `SidePanelFrame` (see "The side panel frame" in
   `packages/entoli_core/lib/view/widgets/AGENTS.md`). A pushed page that is
   navigation over something to read, like the marketplace, gets the same from
   `DeskScaffold`: its bar and search box on the desk, its list on the sheet.
   A form stays a plain page, except the settings of the thing in front —
   a chat's, a project's, its memories — and a short list about it, a chat's
   plan or the paired devices, which slide in over it as a `DrawerRoute`: lifted paper, raised like the sheet where the window is
   wide, and a plain page again on a phone-width window, switching as
   the window is resized. The welcome tour is the one walk of pages with
   a control or two on them that takes it too: its slides are read, and the
   dots and buttons that walk them lie on the desk. In a narrow window the page is the paper, edge
   to edge. What floats over the paper — the composer, a picked row on the
   desk, a card the reader opens, like a marketplace collection — is `Paper`
   (`view/widgets/paper.dart`), lifted by the same shadow. Nothing else casts
   one, and there is no Material elevation tint: `surfaceTint` is
   transparent and no surface is tinted with the accent. The depth rules are
   rule 5.
2. **One accent, for what acts.** Oxblood in light, rose in dark, as
   `primary`: Send, a filled button, a link, the caret, a selected control.
   It is never decoration. Things set apart *within* the paper — the user's
   bubble, code, a field's fill — take the warm `surfaceContainer*` washes.
   Separators are `outlineVariant` hairlines. `secondary` (sepia) and
   `tertiary` (slate teal) are there for Material's components, the shell
   composer and system notices, never as a second brand colour.
3. **Three faces, by what the text is for.** Playfair Display for titles
   (`display*`, `headline*`, `titleLarge`, `titleMedium`). Source Serif 4 for
   what is read: the body tiers, list rows, the conversation. Inter for what
   is pressed or glanced at: `titleSmall`, the `label*` tiers, `bodySmall`. A
   widget picks the tier for the job and the theme gives the face. The only
   family a widget names itself is `monoFamily`, for verbatim text.
4. **The larger the thing, the rounder.** `Corners` is the scale: row 10,
   control 12, card 14, composer 16, bubble 18, sheet 20. Chips and activity
   pills are stadiums. A new radius comes from `Corners`, not a literal. Some
   older widgets still carry tuned literals; move them onto the scale when you
   touch them.
5. **A line before a box, a box before a shadow.** Separate with space or a
   hairline first, a wash or a border next. A shadow only ever means paper
   lifted off what is under it, and it is always `Edition.shadow` through
   `Paper` or `PaperSlip`, never a `BoxShadow` or an `elevation` of a
   widget's own. Depth rules:
   - **One layer of box per surface.** A box set inside a box with nothing
     between them but a tint reads as a flat stack; a list inside a card
     inside the sheet is rows parted by hairlines on the sheet instead.
   - **Lift what is picked up, wash what is set apart.** Something the
     reader taps to open, one of a few laid side by side (a collection
     card), is `Paper` with the shadow: a slip lying on the sheet. Something
     set apart within the text it belongs to (a bubble, code, a field) is a
     `surfaceContainer*` wash and casts nothing.
   - **A lifted thing holds no second lift.** Inside `Paper` nothing casts
     again; a slip's own parts are lines and words.
   - **Paper on the desk, slips on the sheet.** The sheet is the only paper
     on the desk in a wide window; on the sheet, what lifts is small and few,
     never a whole page of cards.
6. **Newspaper, not pen and paper.** The newspaper is in the faces and the
   colours; the sleekness is in the surfaces. No textures, no ornamental
   rules, no small caps or double rules: those belong to the artifacts' page,
   not the app's chrome.
7. **The app and its artifacts are one look.** `model/artifact_style.dart`
   sets the same faces and the same cream, ink and red, so a change to one
   weighs the other.

**Every colour is a role.** `MorningEdition` (`view/edition.dart`) spells out
the `ColorScheme` role by role for each brightness, not seeded: `fromSeed`
tints every surface, and no seed lands on cream paper. What a scheme has no
role for — the desk, the shadow, `success`, the green of a state reached
(the tour's models ready), `merged`, a merged pull request's purple, and
`warning`, the muted ochre of something to notice that is not a failure — is
`Edition`, a
`ThemeExtension` that a widget reads with `Edition.of`. A new colour goes into
one of the two, never into a widget as a literal. The two voice colours are
the one exception, and "The screen" says why.

**`entoliTheme` is the whole of the theming.** It takes a `Brightness` and
nothing else, since light and dark differ by nothing else, and it sets every
component theme the rules reach: the bars, the drawer, fields, cards,
dialogs, menus, sheets, list tiles, chips, snack bars and buttons. A widget
that sets its own colour or shape where the theme already answers is
drifting from the look.

The faces reach it through `fontFamily: bodyFamily` plus a partial `textTheme:`
of the tiers that leave the body face: `ThemeData` applies the `fontFamily` to
the default theme it builds and merges the passed tiers over it. The family
has to sit on the theme's side of that merge. `Theme.of` re-merges the
englishLike geometry *under* whatever the theme carries, so a family on the
geometry side (`englishLike`) would lose to the default's own `Roboto`. All
four families are bundled in `view/fonts.dart` as static instances of the
Google Fonts variable fonts. The engine reads no `opsz` axis, and a variable
`wght` makes every weight request synthesise or clamp.

`inputDecorationTheme` is there because every field and every dropdown in the
app is outlined. Spelled at each of them instead, it was the same literal
twenty-odd times. A field that wants its own border still passes one and
wins: the composer, which is borderless inside its card; the shell
composer's teal outline; and the search box's hairline.

## One control per look

**A control that already looks and behaves as needed is used, not rebuilt.**
Before composing widgets into a control — a switch with its reset, a field under
its caption, a row that opens a prompt — look in
`packages/entoli_app/lib/ui/widgets/`,
`packages/entoli_app/lib/ui/settings/scoped.dart` and the core's `view/widgets/`
for one that does it. Where none matches, make a reusable one there, or refactor
the nearest one until it covers both uses; never a second copy in a page. Two
copies drift: the settings rows were four ways of drawing a switch, and only
some of them had a reset. A control that looks the same but means something else
(`InstalledPicker` beside `ResettableDropdown`) stays apart, and its doc says
why.

## What the settings page can change about it

Light, Dark or Auto (`AppTheme`, stored as `system`, `light` and `dark`),
app-level with no per-chat override: a palette is the app's, not a
conversation's. `MaterialApp` gets both themes, so a system that turns dark at
sunset turns the app with it. The palette, the corners and the faces are the
design, not settings.

`AppTheme` mirrors material's `ThemeMode` rather than holding one. Nothing in
`domain/` imports material, and the name in `settings.json` should not be
pinned to a framework enum's. `view/theme.dart` is the one place that maps
between them, and the label the settings page draws is on the enum.

`main` watches the one field rather than the settings object. Without the
`select`, adding a provider or editing an environment variable would rebuild
the whole app under the user.

Android's splash has followed the system since `minSdk` went to 26 and the
pre-Lollipop `launch_background.xml` could go.

## The keyboard and the caret

Android closes the keyboard on a back gesture and says nothing about it but that
the view insets fell — and on touch the framework deliberately never unfocuses a
field for a tap outside it — so a field tapped once goes on holding the caret
over a conversation nobody is typing in. `FocusFollowsKeyboard` wraps the app in
`main` and is the whole of the answer: it remembers what held focus while the
insets were up and drops it when they fall to nothing. It is app-level because
both halves already are, `MediaQuery` and the `FocusManager`, so every field
gets it and the composer keeps no focus code at all.

It reads `MediaQuery.viewInsetsOf`, so it has to be above every `Scaffold`, which
is what takes the bottom inset out of what it lays out. Being at the root is also
what makes it survive: this was in `_ComposerState` first, whose state goes every
time the `QuestionPanel` takes the composer's place, so its "the keyboard is up"
flag could be false with the keyboard up. Then it was deleted outright, read as a
mechanism that existed only to undo the focus requests going away. It was not:
the insets are the only report of the keyboard closing there is, and the caret
came back with them.

What it remembers is a node, rather than asking what holds focus once the insets
have fallen, because by then focus may have moved — to a pushed route's scope
when the `+` menu opens, or to a reply's `SelectableText`, which is a read-only
`EditableText` and closes the keyboard by taking the focus away from the field.
Unfocusing either of those breaks something that was working, and `hasFocus` on
the node the keyboard was up for is the whole of the test. The gap it leaves is
focus moving straight from one field to another, where the insets never fall and
the second field keeps its caret; closing that means watching every focus change,
which is how a reply's selection would get dropped.

## The app's commands

Everything the app can be told to do by name — a new chat, Settings, pin the
open chat, hide the sidebar — is an `AppItem`
(`packages/entoli_app/lib/app/app_items.dart`), and there are two kinds: an
`AppAction` (new chat, pin, rename, move, delete, stop) changes what happens,
asking first for what it needs — a name, a project, a yes — and a `Destination`
(Settings, a chat's settings, the sidebar, voice mode) changes what is on
screen. Each item's title and keys are plain data (`AppKey`), and its
availability and title (`availabilityOf`, `titleOf`) are pure functions of a few
facts, so they are decided and tested with no widget in sight. The enum's name
is the item's id, which is why one is never renamed: a key, a menu item and
Shortcuts all say which item by it. Settings > Shortcuts lists the ones with
keys, so the page cannot disagree with what answers them; `app_command.dart` is
how Flutter hears and prints those keys.

What an item does is `Commands` (`commands.dart`): one exhaustive switch for
the actions and one for the destinations, with no default, so a new item
does not compile until it does something.
`Commands.watch` is a snapshot of what the app has open taken in a build — so a
menu greys and labels its items afresh as the app changes. It watches only the
facts a menu draws — the open chat's id, whether it is pinned and whether a
turn runs — since every rebuild sends the whole menu to the platform, and a
chat's state changes with each message that lands. `Commands.read` is
the same taken at a key or a click, which `run` acts on.
`availability` is the one answer to whether a command can run now, and why
not — the keys, the menus and Shortcuts all ask it, the menus reading only
whether. A command is not `anywhere` unless it opens one of the
app's own pages, and the rest only run with the chat pane in front: they act
on what it shows, and a page pushed over it is hiding that. Settings over
Settings replaces it rather than stacking a second.

The commands that act on one chat — pin, rename, move, delete — are
`chatCommands`, run on a given chat by `runOnChat` (`chat_actions.dart`): the
sidebar row's menu runs them on its own chat and `Commands` on the open one.
Each is a dialog over a write in `ChatEdits`, and the write works out for
itself whether its chat is the one on screen and whether it is a mirror, so no
caller passes either. The writes are apart from the dialogs because Shortcuts
makes the same edits with no dialog to show — see "Shortcuts" in
`macos/AGENTS.md`. The project's pages beside its chats are
`project_actions.dart`, and `Project` says which of them it has for the
switcher's buttons and the Project menu alike. A mirrored chat runs none of
them from the menu: its state is its home device's.

Two things are deliberately not commands. Next and previous chapter and jump
to latest are the chat page's private scroll state, and offering them would
have the page register itself with the menu while mounted — a second way for
a command to exist, with a lifetime. The new-chat screen's own settings are
held by that screen until there is a chat, for the same reason.

### The menu bar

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

## The composer and the page bars

**The composer's rules are the core's.** `ComposerModel`
(`packages/entoli_app/lib/app/composer.dart`) is what a composer decides apart
from how it is drawn — what is attached, which mode the text puts it in and
which callback it holds, whether Send would do anything, whether Queue is on
offer, where a `!` command runs before the shell has said — and runs every
`ComposerAction` in one exhaustive switch, so a new action does not compile
until it does something. It reads the field through `ComposerText`, which
`ComposerController` implements, so it imports no widget. What it says — the
hint, the send label, how far the field grows — is `composer_words.dart`'s, and
where each action sits is the `Composer`'s `_place`, a switch over the same list
with no default. The chat page owns one model per chat and one `ComposerBinding`
(the turn it sends into, where it is). A say taken back from the tray, a
steer or a queued one, goes back into the model; Reply embeds into the composer on screen, or into the field while a
question stands in its place.

`PageBar` (`widgets/page_bar.dart`) is the bar of every pushed page, said as
data — a `title` and a `subtitle`, how it is left, and its `PageAction`s — and
drawn as an `AppBar`.
`PageAction.overflow` is the one for a bar whose width varies: its `items`
are buttons where the caller says there is room (`spread`, beside a docked
sidebar) and a More menu where there is not. `PageAction.item` is one such
item, a button either way. A bar that would hide its secondary actions in a
menu takes it rather than choosing between the two itself; the workspace explorer's editor
is the first.
