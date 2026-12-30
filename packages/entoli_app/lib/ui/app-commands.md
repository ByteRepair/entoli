# The app's commands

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
whether. While something holds the app (`UiHold.held`, the core's, which the
tutorial takes while it is up) every command is unavailable, and `runKey`
swallows only the app's own shortcuts, so plain typing still reaches a field the
surface lets the user into; the menu bar listens to the hold so it greys
alongside. The tutorial's steps, the copy and the app events they wait on are
`ui/tutorial.dart`'s, and the anchor ids they point at are
`ui/anchor_ids.dart`'s, named for the widget they mark, so a widget carrying
one needs nothing of the steps. Each composer menu entry
carries two: its own and the whole menu's, whose box is the one covering them
all. The tour is ten steps covering a page each. The first introduces Entoli,
and the next asks the user to send a message, so its holes take the field and
the send button and it moves on when a message is written. The composer step
opens the `+` menu itself and points at it, blocked. The Agents and Skills
entries are the live holes of the step after it (`TutorialStep.live`): clicking
either opens its menu and moves the step on (`tutorialCompletionMenuShown`).
The Settings step opens Settings over the chat and points at its whole category
list, blocked; the list lays every row out so a row below the fold is there,
and the guide scrolls it into view. The Projects step brings the sidebar out
and is live on the project switcher, which opens the palette it points at,
blocked. New Project is live until its page opens, and then the page's two
fields and Create are live, the Omada switch left out (the name is only
suggested); creating the project writes a `Plan` chat into it — a prompt and
Athena's reply, no turn run — and opens it. The chat step lights the chat's
workspace and sidebar's project workspace and memories buttons but keeps them
shut; its title bar alone is live, opening the chat settings whose workspace
row it also points at. The project settings step is live on the settings button
and opens its panel, then Delete Project with the confirmation dialog's own
button (`dialogConfirmAnchor`, the core's), which removes the project the tour
made. The last step is the new chat the deletion leaves, blocked but for
Finish, which ends the tour, opens the Entoli welcome party chat (the newest
chat with no project and the welcome chat's title), and records the tutorial as
finished. Skipping records it too.
The tour runs once, when it has not been finished; replaying it from Settings
runs it regardless (`openTutorialIfNeeded(…, force: true)`), so it records
itself again. Finishing clears no draft. A command is not `anywhere` unless
it opens one of the app's own pages, and the rest only run with the chat pane
in front: they act on what it shows, and a page pushed over it is hiding that.
Settings over Settings replaces it rather than stacking a second.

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
