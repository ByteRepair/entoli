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
