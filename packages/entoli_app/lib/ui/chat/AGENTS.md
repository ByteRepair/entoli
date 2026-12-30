# The chat page's state

The page's state and actions. The drawing is
`packages/entoli_core/lib/view/chat/AGENTS.md`; the room itself — its turns,
its schedule, Omada's routing, retry rounds — is
`packages/entoli_core/lib/model/room/AGENTS.md`.

What the page draws in its composer and above the conversation is in
`packages/entoli_app/lib/ui/chat/widgets/AGENTS.md` — read it for "Replying to a
passage", "A command the user ran", "The work, on screen", "The task list, on
screen", "What is running, on screen" and "The agent's browser, on screen".

The chat page itself — its bar, the new-chat screen, the empty-chat body, its
badges and drawer — is in `chat-page.md` beside this file.

## What the turn's extraction kept

Where the turn's extraction kept something, the page says so: the backend's
note stream carries a line for the chat — "Kept N memories." — and a note for
any other chat does not reach this one, since the extraction ran for it. The
page subscribes for the chat's life and cancels the subscription on dispose.


## A chat whose home device is elsewhere

**A page reaches a chat through its `DeviceChat`, never through the host.**
`DeviceChat.model` is the chat's `ChatData`, its snapshot holds the conversation and the facts of where it lives, what drives it
`DeviceChat.driver`, and the few things only the device running it does
`DeviceChat.hosted`, null elsewhere. `ui/` does not import
`app/chat/local_chat_host.dart` or `app/chat/local_chat_source.dart` at all.

**Nothing but its own files and `devices/chat.dart` name the host.** What
drives a chat on the device running it with no page in front of it — serving a
mirror, a trigger's send, voice, the app going away — reads
`heldChatProvider(id)`: a `HeldChat`, whose `hosted` is a `HostedChat`
(`app/hosted_chat.dart`: `TurnDriver`, and what only the device running it does
— `ask`, `interrupt`, `turnDone`, `applyState`, answering an integration,
trying a failed compaction again) and whose `view` is its state's
conversation. Reading either builds the host and loads the conversation, so
`isOpen`, `openHosted`, `isRunning` and `reload` answer for one without
building it. `test/core/import_graph_test.dart` holds both rules.

A mirrored chat is the same two halves behind its own source and driver
(`MirrorChatSource` reading the hub, `MirrorChatDriver` sending to the home
device), in `packages/entoli_app/lib/app/chat/`. See "Driving a turn from the
other end" in `packages/entoli_app/lib/data/sync/AGENTS.md` for the
`TurnDriver` the two share and what the home device takes and from whom.

What a chat is here is `DeviceChat`
(`packages/entoli_app/lib/app/devices/chat.dart`): a `LocalChat`, the
`CopiedChat` kept of a paired device's, or a `MirroredChat`.
`deviceChatProvider` is the one place that asks which, so a page is written once
against `DeviceChat`. Its `driver` is a provider a page watches, null while a
mirrored chat's device is away. What differs in `ChatPage` is stated as
arguments to `_page`: `editing` is what the message row acts through, null where
the chat cannot be written to, which takes the whole edit/regenerate/thread row
out with it; `banner` is a strip, a full-width row under the title bar that the
conversation scrolls beneath rather than one laid over it, and `bottom` is a
composer or a bar saying why there is none.

**A chat moved to another project reloads its host and model, and the move
aborts a running turn first.** The host is a cache of what it read off disk
— project included — so the sidebar disposes it on a move rather than patching
it: the next read comes back from the new project, and the composer composes
against the new project's library from the next message.
`ChatRepository.moveChat` aborts a running turn before closing the shell
and moving, since a turn still standing in the old directories would remake
them under the project it left. Messages already composed keep what their
`/skill` and `@agent` references meant when they were sent — the records are
on the message, not looked up per turn.


## The chats kept in memory

**A chat's host outlives its page, but only for the five chats selected
last.** `localChatHostProvider` is auto-disposed and takes a keep-alive in its
build, which `OpenChats` (`packages/entoli_app/lib/app/open_chats.dart`) owns:
told of every selection by `SelectedChatId`, it keeps the `OpenChats.kept` most
recent and lets the rest go at the next selection or turn end. Kept alive at
all, because going back to a chat should not reload its log; bounded, because a
session that opened every chat held each one's whole `ChatViewState` and
`ChatRoom`.

**Letting go is only closing the keep-alive**, so nothing working is lost:
a chat with a turn running or a browser up (`busyChatsProvider`), a room
still settling or holding what was said to the voice, a turn being started, a background job or an automatic
compaction (the host's own `working`) keeps its link; anything listening — a page,
voice, a chat served to a mirror, a headless send until it reads the reply —
keeps the host until it leaves. A reader that only `read`s the host and acts
at once (an expiry, a move, the sidebar's rename) gets one that lasts until the
next sweep, and an evicted chat read again is built from disk. Disposal writes
the chat's `sm.json` and drops its copy.


## A shared chat

Share makes the chat a link —
`https://share.entoli.byterepair.io/#<zip>`, the zip base64url in the
fragment — or a file of the same zip, `<title>.entoli_chat`. Taking one in
makes a new chat that runs nothing until the user enables it.

See `shared-chat.md` beside this file — what goes and stays, the dialog's two
tabs and `ShareChoices`, how a link's length is measured and `shareFit`, the
share sheet, `ChatShares.import`, and `ImportedBar`.


## Find in the conversation

The bar's magnifier and Cmd/Ctrl+F, `FindBar` in the composer's slot, what is
searched and the state a chat's find keeps are in `find.md` beside this file.


## The chat page

See `chat-page.md` beside this file.
