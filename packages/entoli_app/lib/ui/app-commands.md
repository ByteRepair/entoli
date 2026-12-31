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
one needs nothing of the steps. Each step is one interaction, lighting and
letting through only what that interaction needs; steps are grouped into ten
chapters (`TutorialStep.chapter`), which is the count the guide shows. Each composer menu entry
carries two: its own and the whole menu's, whose box is the one covering them
all. The steps that point into the `+` menu keep it up: the composer menu step
opens it, the agents step reopens it where the guide is walked back to from the
agents menu (the pick cleared away first), and the skills step empties the
composer the pick left a trigger in and opens it again. The chat step closes it
again where the guide is walked back to it. The Settings steps come after the
composer's: the step that opens it empties the composer, closing the menu the
pick left, and pushes the route, the ones after point at a category in its list
(the profile card for Profile) and are blocked, and a step on the chat closes
Settings again when the guide is walked back to it. The guide scrolls a row
below the fold into view, which is why the categories list lays every row out.
The project steps end it: the sidebar's project switcher is lit and live, the
palette it opens is pointed at (its whole list of project rows, then the Anon
row, then My Team) and blocked, the New Project button is live and opens the
new-project page, whose two fields are live until the name is one a project can
be made with (the step only suggests one), and the step after that lights the
Omada switch and the Create button but keeps only the button live
(`TutorialStep.live`). Making the project writes a `Plan` chat into it — a
prompt and Athena's reply, no turn run — and opens it, and the steps left point
at that chat: its title bar is live and opens the chat settings, whose chat
workspace row is blocked, then the sidebar's project workspace and memories
buttons, then the project settings button, live and opening the panel whose
body is blocked, then Delete Project live with the confirmation dialog's own
button (`dialogConfirmAnchor`, the core's) along with it, and finally the new
chat the deletion leaves, blocked but for Finish, which ends the tour, opens
the Entoli welcome party chat (the newest chat with no project and the welcome
chat's title), and records the tutorial as finished. Skipping records it too.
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

**Find in the conversation** is the command that reads the open chat and
changes nothing: it is allowed wherever a chat is shown (`AppFacts.chatShown`),
a mirrored one included, and it opens the chat's own `ChatFind` on its
`ChatSession` rather than going through `runOnChat`, which edits a chat's state.
What it searches and the bar it opens are in `chat/find.md` beside this file's
directory.

Two things are deliberately not commands. Next and previous chapter and jump
to latest are the chat page's private scroll state, and offering them would
have the page register itself with the menu while mounted — a second way for
a command to exist, with a lifetime. The new-chat screen's own settings are
held by that screen until there is a chat, for the same reason.
