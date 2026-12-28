# The chat page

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
