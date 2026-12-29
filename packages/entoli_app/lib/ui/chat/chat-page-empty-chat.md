# The empty chat's body

`_EmptyChat`, the body of both empty screens, and what is drawn on it. Its
project badges are in `chat-page-badges.md`; the device picker and the bar's
`SyncIndicator` in `chat-page-devices.md`.

`_EmptyChat` is the body of both empty screens — `_NewChat`'s, and a chat that
exists with nothing said in it yet, which is what voice mode and a trigger can
leave. It draws the mark, the question, the projects as badges, and a chip per
`/skill` and `@agent` the library holds. The chips are discovery: the composer's
menus are the only place those are named, and nothing names them until the
character that opens one has been typed, so a user who does not know they exist
never finds out. Everything the library holds is offered: everything the user
has written is a menu and `/` is what opens the menu, and the screen scrolls, so
nothing is held back to keep the page short. A paired device's project offers
that device's library, through `Project.library` like its menus. This device's
badges name this device's projects, and are left off only for a `device` given
without `showSyncedCards` — neither of its two screens is that. The new-chat
screen keeps them whichever device is picked, so there is always a way back to
them.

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
slot, the delta grows out of nothing or shrinks into it. With nothing in the
library the row is empty; "Type / for commands, @ for agents." is `_CommandHint`,
drawn above the composer on the new-chat screen rather than in the row, so it
stays whether or not chips are on offer. The question headline sweeps between
its projects' texts: the new question takes over from the first character and
the change front moves progressively towards the end, over 400ms at constant
speed, starting from whatever is on screen so picking another badge mid-sweep
retargets rather than jumps — where two strings agree nothing visibly changes,
so what moves is the divergence toward the end.

**The screen opens settled.** It used to be that the rows animated their first
build too — the screen was grown into, not shown settled — and what that bought
was a page the user opens on that moves before anything has been touched. So
both rows are built `settled`: what this screen is created with is already
there, and everything from the first interaction on animates. The same body
serves an existing empty chat, and it opens settled the same way. The pane keeps
its state across the sidebar's modes (`SidePanelFrame` keeps the child in the
same place in the tree), so a resize or a toggle never remounts the rows. The
say-so is scoped to the row's first build, so content that is not on screen at
that moment — a cold start whose project list resolves a frame later — arrives
the way any change does: animated.

What the headline says is `emptyChatQuestionProvider`: a built-in's shipped
question, else the project's `description` (the settings page's Description
row, its dialog saving an empty field as empty and its reset button the way
back to null), else the app-wide default — and the provider answers one
string, null and empty both meaning "nothing to ask" by the time it returns.
Empty is a value the sweep can be handed — the label stays on the tree and
eats its own tail away rather than leaving it — so setting a description
never unmounts the headline, and the next question's arrival is a change,
not a mount.

Tapping a starter chip types it into the composer through `insertCompletion`,
which is the field's own insertion lifted out of its `State` so both callers
reach it — it sits beside `CompletionField` in `ui/widgets/`, which is the
composer's menu now that the trigger editor writes a prompt too. Both halves of
that mattered.
**Where** it lands is a rule: a skill goes to offset 0, because
`prompt_library.dart`'s `skillReference` is anchored there and
`activeCompletionToken` gates `/` on `start == 0` — appended at the caret it
would be text that looks like a skill, dispatches as none, and is not even
offered a menu. A mention goes at the caret, since `_mention` reads one wherever
a word starts. And it **does not ask for the focus**, which is the composer's
other rule — see "The keyboard and the caret" in
`packages/entoli_app/lib/ui/AGENTS.md`.
