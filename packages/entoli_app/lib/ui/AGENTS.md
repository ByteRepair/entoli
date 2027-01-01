# The look of the app, and the keyboard

## Opening a link

`PlatformLinkOpener` — why it is here rather than under `core/platform/`, the
artifact server, the web view and the launcher it is handed, and a mirrored
chat's artifacts — is in `link-opener.md` beside this file.

## Links into Entoli

Every `entoli://` form and an opened `.entoli_chat` — what each means, and how
each platform hands one over — is in `incoming-links.md` beside this file.

## The theme

The rules of Morning Edition — the two depths, the one accent, the three
faces, the corners, the depth rules and the colour roles, with how the theme
is assembled — are in `morning-edition.md` beside this file.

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

Being above every `Scaffold` is why it also publishes the keyboard's state as
`KeyboardUp`: a page under a `Scaffold` cannot read the inset for itself, so
what needs it — the strips above the composer folding to make room — reads
this instead.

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

How the app names, shows and runs its commands is in `app-commands.md` beside
this file.

### The menu bar

The menu bar's layout, port and sync, and the sidebar it toggles, are in
`menu-bar.md` beside this file.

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
