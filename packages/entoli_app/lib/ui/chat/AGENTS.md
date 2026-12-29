# The chat page's state

The page's state and actions. The drawing is
`packages/entoli_core/lib/view/chat/AGENTS.md`; the room itself — its turns,
its schedule, Omada's routing, retry rounds — is
`packages/entoli_core/lib/model/room/AGENTS.md`.

What the page draws in its composer and above the conversation is in
`packages/entoli_app/lib/ui/chat/widgets/AGENTS.md` — read it for "Replying to a
passage", "A command the user ran", "The work, on screen", "The task list, on
screen", "What is running, on screen" and "The agent's browser, on screen".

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

One app bar, whichever layout it is drawn in. Narrow, the sidebar is
`ChatPage`'s own drawer rather than a shell's — two bars stacked was the app's
name over the chat's, saying nothing twice. **It names the chat, always**: the
title, the project, and the pin or the countdown. It followed the scroll
position at first — the mark and "Entoli" at the top of the list, the title once
past it — and that put the app's name where the chat's belongs for every
conversation short enough not to scroll, which is most of the ones being
started. The mark is still on the bar for the two places there is no chat to
name — the new-chat screen and a chat being read off disk.

**The bar grows with what it has to say.** Every line is counted, the title's
own included, and Material's 56dp toolbar is only the floor. Counting up from
the toolbar instead — on the grounds that one detail line fits inside it —
holds at the default text size and nowhere past about 1.2, since the title
scales with the line under it: an Android phone set to a large font was
clipping the countdown off a chat that had nothing else to say. Counted rather
than measured — a bar that sized itself to its text would have to lay the text
out to know its own height, and a `Scaffold`'s `appBar` has to answer that
before it is built — which makes the count a thing that can drift from what is
drawn. So it is not a second list of conditions: `_details` is the only place
they are written down and `_barHeight` counts what it returned. Every row is
then *held* to the number counted for it rather than measured against it —
`_TitleLine.height` for a detail line, `_titleHeight` for the title — so what
the bar adds for a line is what the line takes, at any text scale, and the
count cannot drift from the draw. Nothing is padded: the sum is the height.

The conversation is a column of `readableWidth`, centred. A phone gets the
whole screen and a monitor gets a line that can be read back to the start of.
The composer is inside that column rather than under it: a centred conversation
over a full-width field is a field twice the width of what it is answering.

**Nothing selected is a new chat.** There is one empty screen rather than two,
and it is `_NewChat` — what is missing is the first thing to say, and the
composer to say it in is already under it. The pane that used to stand in front
of it offered New Chat, New Voice Chat and Open Chat, and all three had become
the same thing said twice: New Chat was a button that led to a page whose only
content was somewhere to type, the voice one is the composer's own circle, and
Open Chat is the drawer the bar already opens.

**And it is only a screen.** Nothing is created to stand behind it: no chat, no
`LocalChatHost`, no `ChatData`; only the composer's draft is kept, in
`<dataDir>/state.json`.
The project is `selectedProjectProvider`'s
— or another device's copy of it picked on the screen, `NewChatSession.place` —
and the settings are `_NewChat`'s own, and `Project.startChat` spends both on a
`createChat` at the moment the first message is sent — or, for a paired
device's project, asks that device to make it (see "A paired device's project,
while it is open" in `packages/entoli_app/lib/data/sync/mirroring.md`). So a screen
nobody typed into leaves nothing, which is the property this has to have, and
it gets it by choosing *when* to create rather than by holding something unsaved
— see "Starting a chat, and naming it" for the eleven branches that bought.

What that removes is a whole class of question. There is no draft to be at one
end of `ChatPage`'s three arms, so nothing has to make a chat during a build,
or after a frame, or exactly once while `AppShell` remounts the pane across
`navBreakpoint` — the one-at-a-time guard on `startNew` existed for that
remount alone. There is nothing to draw while it happens, so no blank frame
that reads as a page which could not load. And **switching project no longer
touches the pane**: `selectProject` writes a provider the screen watches, so
the badge redraws and the composer keeps what is in it, where before the screen
was torn down and rebuilt around a fresh draft.

The sidebar's New chat button and the assistant gesture are `openNewChat`,
which selects nothing and closes the drawer. Every other `select(null)` —
switching project, deleting the open chat, deleting them all — lands here too,
and now means what it says rather than "and quietly make one".

**Voice mode keeps the same rule**, and there is no exception left anywhere in
the app: `startVoiceChat` opens the dock on no chat and `VoiceController` makes
one when it hears the first word, so a session nobody spoke in leaves nothing
either. It makes that chat with the new-chat screen's draft — where it goes and
the settings it is made under — whichever way voice mode was opened. What that
cost is written up in "Taking turns" — the session had to stop being keyed on
the chat to be able to exist without one.

The two places that create, then, are the two that have something to put in a
chat: `Project.startChat`, holding a message, and the voice controller, holding an
utterance. Both go through `SelectedChatId.create`, which is a method on the
notifier rather than a function beside the widgets for a plain reason — a
`Notifier` has a `Ref` and no `WidgetRef`, and the voice controller is one.

There is no exception for a paired device either: with one of its projects
picked, nothing selected is the new-chat screen for that project, its question
and starters that device's, and the first message asks the device to make the
chat.

`NewChatSettingsPage` (`chat_settings_page.dart`) is the settings of a chat
that does not exist yet: the model, the approve mode, the sandbox, the
permission rules, the memory switch and the TTL, which are values and need
nothing to hang on. Save hands
a `ChatMeta` back rather than writing a file, and the new-chat session holds
it until `createChat` spends it. Its `ChatSettingsDraft` edits a copy, so a
page backed out of leaves the screen with what it had.

**A page of its own rather than a mode of `ChatSettingsPage`** — the two
share their rows through `ChatSettingsFields` — and the session's state
rather than a provider, both for the same reason. Folded into the chat's own
page it was null checks through a page whose subject ordinarily exists; and
held in a provider the settings outlive the screen, staying armed to land on
whatever chat is created next, in whatever project.

A chat's own page adds what a chat on disk has: its id, its workspace, the
context (`ContextPage`, a card per participant with one bar of what fills
its window, and under it a warning for each large instruction
file the turn loaded) and Delete. Delete works where the chat has no
`state.json` to read, and closes the pages over it once the write has gone
through: a refused delete leaves the page up to say so, as a failed Save leaves
Save to try again. A mirrored chat's page leaves off what is its home
device's — the model, the sandbox, the permission rules — is not saved while
the device is away, and is read again when it comes back.

`_EmptyChat` is the body of both empty screens — `_NewChat`'s, and a chat that
exists with nothing said in it yet, which is what voice mode and a trigger can
leave. It draws the mark, the question, the projects as badges, and a chip per
`/skill` and `@agent` the library holds. The chips are discovery: the composer's
menus are the only place those are named, and nothing names them until the
character that opens one has been typed, so a user who does not know they exist
never finds out. Everything the library holds is offered: everything the user
has written is a menu and `/` is what opens the menu, and the screen scrolls, so
nothing is held back to keep the page short. A paired device's project offers
that device's library, through `Project.library` like its menus; its badges are
left off, since they name this device's projects.

**The row is off until it is asked for**, by the switch in Settings > General >
Appearance > "Show command chips in start page" — `showCommandChips` in
`settings.json`, false by default and written only when on, the way `autoUpdate`
is written only when off.

**Both rows are `ChipRow`s** (see "Shared UI" in
`packages/entoli_app/lib/ui/widgets/AGENTS.md`), which is why nothing here snaps
when the set changes: picking a badge grows its check, the row re-flows around
the growth, and a badge pushed onto a new line glides there rather than
teleporting — that case is why the position mechanism paints rather than wraps.
A change of project swaps the starters per chip — what both sets share keeps its
slot, the delta grows out of nothing or shrinks into it — and with nothing at
all in the library the "Type / for commands, @ for agents." line is an entry of
the same row, so it gives way to the first chips through the same motion. The
question headline sweeps between its projects' texts: the new question takes
over from the first character and the change front moves progressively towards
the end, over 400ms at constant speed, starting from whatever is on screen so
picking another badge mid-sweep retargets rather than jumps — where two strings
agree nothing visibly changes, so what moves is the divergence toward the end.

**The screen opens settled.** It used to be that the rows animated their
first build too — the screen was grown into, not shown settled — and what
that bought was a page the user opens on that moves before anything has been
touched. So both rows are built `settled`: what this screen is created with
is already there, and everything from the first interaction on animates. The
same body serves an existing empty chat, and it opens settled the same way. A
remount across `navBreakpoint` rebuilds the rows, and they open settled again,
which is right: that remount *is* the screen appearing. The say-so is scoped
to the row's first build, so content that is not on screen at that moment — a
cold start whose project list resolves a frame later — arrives the way any
change does: animated.

Under this device's badges, and only on the new-chat screen, sit **the paired
devices' badges** (`paired_project_badges.dart`): for each device that has
any, a `ConversationSeparator` line naming it (with "· offline" while it is
away), then its projects as `ProjectBadge`s, the default included, a project
there rather than nothing selected: all it listed while it is connected, and
while it is away those with a chat kept here, or the one being read. They come
from `projectListingProvider`'s `apart`, the sidebar switcher's own list, and
are not drawn in the combined project view, which folds them into this
device's. A project that leaves it while selected gives way to this device's
default one (`placeSelectedProjectProvider`). Ticking one is
`selectProject`; unticking it is this device's default. This device's badges
stay on screen whichever device is picked, unticked, so there is always a way
back. All of the projects sit above the `/`-`@` chips, so a pick changes only
what is below it and nothing above moves. They are `_EmptyChat`'s only under
`showSyncedCards`, which `_NewChat` alone passes: an existing empty chat has
no business listing other devices under its question.

**Where the next chat is made** is the new-chat screen's own, wherever the
combined project view folded a project's copies into one badge:
`NewChatDevicePicker` (`new_chat_device.dart`) sits centered under the badges,
only in that view, only on that screen, and only while one of the group's other
devices is up to make the chat on — a project on this device alone, or whose
devices are all away, says nothing. It opens and closes through an `Unfold`, so
its height eases rather than snapping and the chips around it move with it. A
chip saying "On Desktop" or "On this device" opens a checked menu of the group's
`places` (a device that is away listed and disabled), and a project only an up
paired device has is a plain label saying which, with nothing to pick. The pick
is `NewChatSession.place`, not `selectedProjectProvider`: combined view holds
the selection to the group's `home` (`placeSelectedProjectProvider`), so the
only place for a per-chat device is the screen that makes the chat. Changing the
project badge — or picking the group again in the switcher, which `ProjectPicks`
counts every pick for — resets the place to the group's home; a chosen device
that goes away, or whose copy leaves the listing, puts the place on a copy the
group has that is online (this device's where there is one). `send` starts the
chat on the place, so the question, the starters, the composer's device and the
settings all follow it. **Voice mode is this device's** — a mirror's voice is
its home device's — so the composer's voice button and the Voice Mode command
are both off where the chat runs elsewhere: the command reads the place through
`NewChatDraft`, the screen's place and settings together, which is null while
that screen is not up.

In the new-chat screen's bar, **`SyncIndicator`** is a dot saying whether any
paired device is connected, and opens the **`DevicesDrawer`**: those devices, to
connect and disconnect, over a button to Settings > Sync. With none paired it is
not there. A device's row (`PairedDeviceRow`) and Connect All
(`connectAllProvider`) are that page's own.

What the headline says is `emptyChatQuestionProvider`: a built-in's shipped
question, else the project's `description` (the settings page's Description
row, its dialog saving an empty field as empty and its reset button the way
back to null), else the app-wide default — and the provider answers one
string, null and empty both meaning "nothing to ask" by the time it returns.
Empty is a value the sweep can be handed — the label stays on the tree and
eats its own tail away rather than leaving it — so setting a description
never unmounts the headline, and the next question's arrival is a change,
not a mount.

The badges are the same discovery for projects: the switcher at the top of the
sidebar is the only other place one is named, and on a phone the sidebar is a
drawer. Picking one is `selectProject` — the switcher's own action, lifted out
of `_ProjectMenu` so that nothing that switches projects can come to disagree
about what switching means. Deleting one goes through it too. **The badge is
where the project changes**, and on this screen that is the whole of what
happens: `selectProject` writes the provider, the row redraws, and there is no
chat to take along or leave behind. Which badge is picked out is the open
chat's own project where there *is* one, rather than
`selectedProjectProvider` — so on a chat that exists the row says where this
conversation is, and on the new-chat screen it says where the next one goes.

**The default project is nothing selected**, and so has no badge. It is not a
project beside the others — it is the absence of one, which is what `null`
already means everywhere else it is written down. A `Default` badge would say
otherwise, and would be a thing to press to get back to where the app opens.
Pressing the selected badge is that instead, which makes the row a set of
toggles rather than a set with one always down.

The built-in projects have badges, and they are always on offer: `everyProject`
leads with them after the default, so a user who has never made a project sees
the built-ins alone rather than nothing. What the row names for one is its
label, not its directory — `Anon`, not `anonymous` — the same rule the
menus and the title bar keep. A built-in's badge carries its icon as the chip's
avatar, and the sidebar's project menu shows the same icon beside the label; a
user project has neither, since only a built-in ships one.

Tapping one types it into the composer through `insertCompletion`, which is the
field's own insertion lifted out of its `State` so both callers reach it — it
sits beside `CompletionField` in `ui/widgets/`, which is the composer's menu
now that the trigger editor writes a prompt too. Both halves of that mattered.
**Where** it lands is a rule: a skill goes to offset 0, because
`prompt_library.dart`'s `_skillReference` is anchored there and
`activeCompletionToken` gates `/` on `start == 0` — appended at the caret it
would be text that looks like a skill, dispatches as none, and is not even
offered a menu. A mention goes at the caret, since `_mention` reads one wherever
a word starts. And it **does not ask for the focus**, which is the composer's
other rule — see "The keyboard and the caret" in
`packages/entoli_app/lib/ui/AGENTS.md`.

`NavDrawer` is that drawer, and the only thing it says is a width: below
Material's compact breakpoint it takes the whole screen, since 304dp of panel on
a phone leaves a strip of chat nobody can read and nothing else. A width rather
than a platform check, which is how every other question of room is answered
here — `navBreakpoint` above it, the bubble's share of the line below. It is
shared with the settings page's categories, which is worth it for the back key
alone: the paragraphs below are what a second copy would have to get right.

The back key takes two halves, and a `Drawer` only brings one. An open one puts
a `LocalHistoryEntry` on the route it sits in, and a route holding one answers a
pop by dropping the entry rather than leaving — so if the press arrives, the
right thing happens. It does not arrive. Android forwards one only while the
framework has claimed it through `SystemNavigator.setFrameworkHandlesBack`; that
is dispatched off a `NavigationNotification`; and the only things that recompute
one are the `Navigator`'s route list changing and a `PopEntry` registering.
Opening a drawer is neither. So the platform still holds the `false` it was told
when the app had one route, keeps its own callback disabled, and finishes the
activity without Flutter hearing anything.

`PopScope(canPop: false)` in the drawer is that `PopEntry`, and claiming the key
is what it is for — not the pop, which the history entry would have handled.
`ModalRoute` consults its pop entries *before* `LocalHistoryRoute` gets a say,
so the scope does reach `popDisposition`, and the `doNotPop` it forces is what
makes the notification claim. After that the claim is all of it: the press comes
in, the route declines to pop, and `onPopInvokedWithResult` closes the drawer by
hand.

This shipped broken once, and why is worth more than the fix. A widget test
presses back through `handlePopRoute`, which calls the framework directly and
never consults the platform — so the missing half was exactly the half the test
could not see, and it passed against a build that closed the app on a phone.
Anything asserting about the back key needs `frameworkHandlesBack` beside the
press.

## Find in the conversation

**Find is the titlebar's magnifier and Cmd/Ctrl+F.** It is `AppAction.findInChat`,
which is why it is in Settings > Shortcuts and in the Chat menu too, and it is
the last of the bar's actions, after the plan's, so its slot stays put whether
or not the chat has a plan. The bar's own actions — chapters, the plan with its
progress, find — are one list (`_ChatTitleActions`) handed to
`PageAction.overflow`: buttons where the bar has room, else the labelled More
menu in a window narrower than `compactWidth` — three dots, the glyph the
editor's More menu draws too, so it is not the sidebar's hamburger. The
running-turn spinner stays outside either. Chat
settings stays the title strip's tap and delete stays at the bottom of chat
settings, so neither moves into the menu. It is drawn on any chat on screen, as
the command is available on any chat shown (`AppFacts.chatShown`) — an empty
chat included,
since the two answers should not disagree — and it only reads, so a mirrored,
imported or view-only chat has it as well. On a chat that already has the bar
open the command re-focuses the field and selects what is in it rather than
closing it, the way a browser's Find does; the field's first tick is read when
the bar mounts, so the first command after it is not taken for one already
served.

The bar (`FindBar`, `ui/chat/widgets/find_bar.dart`) takes the composer's slot —
same width, `Paper` and corner, in place of the composer, a question, the
imported and view-only standings and the voice dock alike. The turn's own
surface (`TurnSurface`: an approval, the waiting tray, what is running, the
browser's prompts, the task list and the work strips) stays above it, where the
composer would have had one, so a turn blocked on the user is not hidden by a
search. The bar's field and buttons are one `TextFieldTapRegion`: on a desktop
any other press in the bar would drop the field's focus and Enter and Escape
with it. The draft survives because it is the `ComposerModel`'s, not the
field's; the composer being unmounted stops its dictation. Enter and Shift+Enter
step, Escape closes, and the field soft-wraps a long query instead of taking a
newline, since Enter means Next. The counter says nothing on an empty query,
"No matches" with the steps disabled where nothing matches, and `x/y` otherwise.
A query starts on the first match at or after the top of the view
(`ConversationView.topMessageId`), wrapping to the first where none follows.

**What is searched is what a row draws**, in `findInChat`
(`packages/entoli_core/lib/transcript/find.dart`): a reply's markdown as it
reads once drawn — a soft line break as the space the renderer puts there, a
hard one as a newline, code keeping its lines (`RenderedOutline.drawn`) — the
notices, a `!` command as typed, an error worded as it is drawn (with the
`Error:` the app puts in front of it, from the `Translations` the page hands
in), and a steer as the bubble of its own it is. What a message says and which
bubble it is in comes from `MessageLayout.blocks`, the layout `MessageBubble`
draws from, and the number is the block's own (`BubbleBlock.number`),
numbered by the layout: every steer counts, empty or not, and a compaction cut
inside a reply opens the next bubble (`cutOfMessage`). The page hands in the
`ActivityCatalog` and a `SettingReader` that laying a message out needs, and
the `DrawnMarkdown` on the chat's `ChatFind`, which keeps each reply's drawn
markdown by its source under a budget of characters, evicted oldest-first, so
a keystroke lays out only what changed and switching chats drops the cache
with the session. Matching is literal, case-insensitive and left to right, and
never the markdown source — a query of `**` matches nothing. `findNeedle` and
`findOccurrences` are the whole rule, and the painter counts its boxes with
them too, so what the model picked and what is drawn cannot drift apart. Tool
and activity labels, thinking and shell output are not searched: those are
chrome over what was said, or not in a bubble at all. A reply still arriving is
drawn as raw text while its count is from before the turn, so a query that
matches only the raw markdown can be painted there before its turn ends.

**State is one `ChatFind` per chat, on `ChatSession`** (`app/chat_find.dart`),
so switching chats closes find and a chat reopened has its last query; what
find has drawn of the chat's replies lives there too, so it goes with the
session. The page
memoizes the matches against the chat object and the query, and while a turn is
writing, only against the message count and the last message's id: a reply
still arriving is searched again when it ends rather than on every token, and a
change while nothing is running — an edit, a reaction, an error landing — is
searched as soon as the chat changes. A match the reader was on is kept by
`sameAs` across that change and clamped where it is gone. The `GlobalKey` that
leads to the picked bubble's highlight is on that bubble alone, held while find
is open and dropped when it closes.

A step to an occurrence in the message already on screen does not move its row:
`revealHighlight` scrolls the occurrence itself into view, off the rect its
emphasis was painted from, stopping any move in flight, and leaves the view
alone where the occurrence already reads. Where the reader has scrolled that
row out of the list so it is no longer built, the step goes through
`revealMessage` instead, as a step to another message always does: those go for
the occurrence in one move, bending onto it once the list has built its row,
rather than stopping at the reply's top and then going on to the words. Both
stop the turn's follow, and Jump to Latest is the way back to the end.
