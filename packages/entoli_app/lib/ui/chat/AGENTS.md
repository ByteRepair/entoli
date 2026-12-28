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

Share (a chat's row menu, its settings page, and the Chat menu) makes the
chat a link: `https://share.entoli.byterepair.io/#<zip>`, the zip base64url in
the fragment, which a browser never sends to the server; or a file of the same
zip, `<title>.entoli_chat`, which has no cap. The zip is a data
directory of that one chat — the stamp, `share.json` naming it, and the chat
under the default project — so unpacking it is `AppConfig.load` over a
directory like any other, and a link from an older build is brought up by
the migration chain (`packages/entoli_core/lib/store/chat_share.dart`).

**What goes is the conversation, never the setup.** `conv.jsonl` and the
sub-agents' transcripts always go; the state goes stripped to id, title and
dates and marked imported; `meta.json`, the project, the pin and the TTL are
the sharer's and stay. The system prompt, the tools and the profile were
never in the log. Everything else is picked: the chat's attachments, its
artifacts, and its workspace files.

**The dialog** (`share_chat_dialog.dart`) is framed as the project palette is,
search over every row, arrow keys and Ctrl+Space. It has two tabs over one list,
**Link** and **File**, each a `ShareTarget`
(`packages/entoli_app/lib/app/share_targets.dart`): what its footer says, which
ticked sections it leaves out, and what Share closes the dialog with — a link
for the share sheet, or the zip for `BackupHandoff.save`, the backup's route out
(a save dialog, Android's share sheet). The ticks and what they cost are
`ShareChoices` (`packages/entoli_app/lib/app/share_choices.dart`), one for both
tabs, so switching keeps them. It opens on Link, or on File once the
conversation alone is measured too long for any link. **Chat Attachments** is
its first line, one box for every attachment, its list collapsed under an arrow;
a divider, then Artifacts by their card's title and the workspace by path. A
file `isShareIgnored` names — a secret by its name — starts unticked and says
why; a credentials or build folder is one unticked line, not walked, and ticking
it sends everything under it.

**Nothing is left out unseen.** The link is capped at `appLinkMaxLength`
(`packages/entoli_core/lib/model/link_bytes.dart`), the cap every link Entoli
makes shares, and what does not fit is shown before Share, not reported
after: the sections that would go are drawn in red, and
every tick moves it. A zip compresses each member alone, so the link's length
is the conversation's cost plus each ticked piece's, exactly — what is ticked
together is compressed together, once (`ChatShareSource.measure`, one
`compute`), and `shareFit` (`packages/entoli_core/lib/model/chat_share.dart`)
sums them. Share joins those compressed members as they are rather than
compressing again. A piece whose size alone is past what deflate could bring
under the cap is answered a bound past it, never read.
Whole sections go, the workspace first, then the artifacts, then the
attachments, since those are what the conversation shows; a conversation too
long alone disables Share on Link. Share packs exactly what is ticked and not
red. File leaves nothing out and its footer is the zip's size; it needs every
piece's real size, so switching to it measures again what Link only bounded
(`measure(exact: true)`). The
share sheet takes the link, through `shareSheetProvider`, which `main` binds
to `packages/entoli_share` (see its `lib/AGENTS.md`). Where it declines —
Linux's would be a `mailto:` — or does not open, the link is copied.

**Taking one in** is `ChatShares.import`, from a link or a `.entoli_chat`
opened with the app (`ChatFileLink`, see "Links into Entoli" in
`packages/entoli_app/lib/ui/AGENTS.md`): a new chat under a new id, in the
project on screen, its workspace and attachments with it, opened. The zip is
unpacked to a temp directory and `ChatStore.importChat` takes it in —
renamed into place where the filesystem allows, its state saved through the
store and its `resources/` locked. Only what a share packs is unpacked: a
`meta.json` in a hand-made zip would otherwise set the chat's approvals and
sandbox. Two imports
of one link are two chats. An imported chat runs nothing: `ImportedBar` stands
in for the composer, saying anything in it could be malicious — drawn, like
the setup and offline bars, as a `StandInBar`, and on a mirror with no
buttons, since the home device enables it — its messages offer no edit,
regenerate or reaction, voice mode will not open on it, and
`ChatRepository._turnSettings` refuses a turn for it, since a resume, a
paired device or a trigger reaches a turn without the composer. **Enable
Chat** (`ChatEdits.enable`) deletes the workspace files that came with it first, so no command
runs over them; **Enable and Import** keeps them. An attachment that was not
shared is drawn as its box with a stop sign, and a turn reads past it.

The viewer, where the app is not installed, is `packages/entoli_share_viewer`.


## The chat page

See `chat-page.md` beside this file.
