# The chat page's widgets

What the page draws in the composer and above or beside the conversation: the
composer's cards and `!` dress, the goal and task rows, what is running, and
the agent's browser. Drawn by the widgets in this directory.

## Replying to a passage

The selection menu offers **Reply** beside Copy, wherever Copy is. It hands
the composer the selection as a copy's plain half reads — markdown — and
clears the selection, the passage having gone somewhere. The composer draws
it as a card; the message sends it as a blockquote, a blank line either side
of it, because markdown reads a line straight after a `>` line as more of the
quote. A reply is quoted under its author's handle, `> @scout` and an empty
`>` line above the passage: the handle is an ordinary mention, which is what
routes the answer to them (see "The contract between direct and Omada chats"
in `packages/entoli_core/lib/model/room/AGENTS.md`); the user's own message
carries none. `Quote` (`model/quote.dart`) is that blockquote both ways.
Reply is in a message's action row too, beside its copies: the whole message
selected and replied to, which is what `Quote.of` builds when it is given no
passage, so the two Replies cannot drift apart.

**A card is one character of the field.** The encoding is the core's,
`EmbedText` (`packages/entoli_app/lib/app/embed_text.dart`), which knows an
embed only as its markdown and whether it is a block; `ComposerController` is
the Flutter field over it, handing each `ComposerEmbed` a private-use code point
and drawing it as a `WidgetSpan`, so the composer is still one `TextField` and
everything it does — the `/` and `@` menus, the shortcuts, paste, undo, the
keyboard and its IME — carries on across a card without being told about one:
the caret steps over it, Backspace deletes it, undo brings it back. A column of
fields and cards was the other design, and every one of those would have had to
be taught to cross a seam. Its `text` holds the characters; its `message` is
what is sent, each embed written out, and is what everything asking what the
user is saying reads. `message =` is the inverse — a paragraph a reader claims
comes back as its card — so a message taken back returns as it was composed. A
new kind of thing in a message is a subclass of `ComposerEmbed` and, if it
should come back, a reader.

Quotes are added at the end with the caret put under them, so what is typed
next answers the last; with nothing typed between, they stack a blank line
apart, a line left to answer the one above later. **Reply focuses the field**
— the one thing that asks the composer for its focus, since choosing it is
asking to write — because a caret left wherever it last was, or put down by a
click, lands beside the card: a card is most of the field. A card is laid out
as wide as its line, so what is typed beside one wraps under it, and `message`
sets a block apart with a blank line however the field had it.

**Reply types a real line break under the card**, and while nothing is typed
on that last line the field draws the break as an invisible word joiner
instead: an empty last line is laid out as tall as the line above it, the
card's. Why a joiner and not a spacer is on `ComposerController._lineUnder`.
A field's lines are held to
the text's height unless it is given a strut that is not forced, so the
composer gives one while it holds a card — and two more lines of height for
each, rather than scrolling the cards away under the line being typed.


## A command the user ran

`!` in the composer sends the message to the shell instead of the model, and the
composer says so from the bang alone: the hint becomes "Shell command", the
field takes the mono face and a terminal mark, the outline changes colour and
Send becomes Run. Drawn rather than only obeyed — `!` sends the message
somewhere else entirely, and nothing else on screen would say so before it is
pressed. The `/` and `@` menus are off inside one, since neither expands
there.

Where the command will run is drawn too: the shell is the chat's own and a
`cd` in an earlier command moved it, so a row over the field shows the
directory the shell is standing in, live off the shell's own report — and
where the shell has said nothing yet, worded in the guest's own vocabulary
where it has one (IshShell seeds and falls back through `guestRoot`; the
host path the session is keyed by is not where anything stands in the
guest). A tap copies the path out, since a path is one of the things the
user types at the command rather than one to re-derive.

The prompt is drawn as the command it is: no markdown, the mono face, and the
surface a code block sits on rather than the colour the things the user said are
in. It is an ordinary message underneath — the `!` is what `conv.jsonl` keeps —
so editing it or regenerating it re-parses to the same command.

The reply is a `ShellRunBubble` and nothing else: the output in a `CodeBlock`,
and under it what the command exited with. Unhighlighted, because output is not
a language and guessing one would colour a stack trace as though it were. A
command that printed nothing says so on the exit row, rather than leaving a
strip that reads as an answer cut off. What is behind all this is "Running a
command yourself".


## The work, on screen

`/goal` and `/plan` are dressed as the callbacks they are, the one dress every
callback shares; what differs is the send button, which `callbackSendLabel`
names from the callback the core says is typed — "Set goal", "Pause goal",
"Clear goal", "Resume plan" — as it names `/compact` "Compact". A label per
callback, since a button saying "Compact" over `/goal pause` was the dress
claiming more than was true.

The chat's tracked work shows twice. **Where it stands now** is the row above
the composer — `WorkStrip` — one strip for the work the chat holds, a goal or
a plan and never both: the goal's status and objective, or the plan's state,
title and "n of m tasks done", with its pause or resume where it has one, and
clear, each button sent as the `/goal` or `/plan` command it is. A cleared plan
draws nothing. **Where it moved** is a `MarkRow` in the conversation for each
`goal` or `plan` record, after the message it names: an activity label in the
reply's gutter, "Goal set: …", "Plan paused: …", "Plan cleared: …" — "Replaced
by a goal." and "Replaced by a plan." among the reasons — and "Plan answered:
…" for a command that changed nothing, opening the same kind of drawer every
activity has. The drawer says the state the work was left in, why — the user's
pause, the reviewer's verdict — and for a goal the prompt as the model was
given it. Off the log, so a restart draws the same rows and a rewind takes them
away with their message.


## The task list, on screen

The chat's newest `todo` list shows above the composer beside the goal's row —
`TodoStrip` — done over total and the core's `TodoWords.headline`, unfolding
in place to every task. `TodoStrip` and `WaitingTray` draw in `StripFrame`: a
header row whose chevron turns as its body unfolds (`Unfold`). It stays the
chat's across turns (`ChatTodos.todos` over
`TodoList.latestIn`; see "The task list (the `todo` tool)" in
`packages/entoli_core/lib/agent/tools/AGENTS.md`): a new prompt leaves it up, as does
a say queued behind a running turn; it disappears when the list is replaced or
cleared, and a finished list stays until then, saying it finished. Each `todo`
call in the reply is a label (`TodoActivity`) reading as the task it moved to,
"Task 2 of 5: …", opening to the list as that call wrote it; not spoken.


## What is running, on screen

`TurnSurface` stacks what stands above the composer, from the top: Continue,
the approvals, what the browser needs, what is running, the says the turn has
not read, the task list, and the goal. Every strip on it sits on
`StripSurface` — the margin, the wash and `Corners.row` — a `Material`, so the
ink of a tap lands on the wash rather than under it.

`RunningStrip` is one row in `TurnSurface` above the composer. What is on it
comes from `runningSources` in `packages/entoli_app/lib/app/running.dart`, a
`RunningSource` function per kind of thing a chat can have running — the
browser's tab, background jobs, sub-agents — each supplying `RunningThing`s: a
label, the group it is gathered under, and what it opens (`Opens`: an activity's
detail or the browser's tab), which opens itself through the UI's hand-off. The
strip knows nothing of what they are; a new kind is a source added to the list.
Things with no group stand alone ahead of the groups, which is where the
browser's tab goes. It has no surface of its own; the pills are the row. It
scrolls sideways, and a mouse wheel over it scrolls it without Shift, claimed
through the pointer-signal resolver the way the browser card claims one. Each
group ("2 background tasks running") is closed by default, which a tap opens to
a pill apiece inside it and closes again; the group's own surface stays around
the pills, which slide in from its left edge at their own size as the group
widens, fading in. Open or closed is the strip's own state, not the chat's.
Every pill is a `RunningPill`, the browser's included.

A pill opens the same drawer its label in the reply opens, from the same
view: a sub-agent's follows the turn through `chatViewProvider`, and a
job's is the job's (below).

Jobs are not turn-scoped: a pill per job the chat is running (see
"Background jobs" in `packages/entoli_core/lib/agent/tools/AGENTS.md`), gone when it
ends. They come from the room's `ChatViewState.runningJobs`, which a mirror
never fills, so a mirrored chat draws none. A job a call is waiting on
(`ShellJob.blocking`) has no pill: its call is drawn in the reply, with what it
is printing, and its card offers Stop and Run in the background.


## The agent's browser, on screen

The sidebar's spinner (and the project palette's) reads `SidebarChatMeta.running`,
which `SidebarData` sets from `busyChatsProvider` — a turn running *or* a browser
tab open — and for a mirror from `RemoteChatEntry.running`. A chat whose browser
is up is active between turns, and with the browser hidden nothing else on
screen says so.

`browserRunning` gives the first pill of `RunningStrip`, standing alone, for as
long as the chat has a browser tab open — which is not turn-scoped: the tab
outlives the turn that opened it, until the chat is deleted or its own idle
timeout closes it (the process quits once no tab is open). It reads the tab
straight off `agentBrowserProvider` rather than through the controller's view
state, since the tab is the browser's, not the turn's — through a provider over
the tab's listenables, so the row rebuilds as the page changes — and draws
nothing on a mirrored chat, whose browser is on the device it came from. The
pill names the page's host; tapping it opens `BrowserCard`, a dialog of the
tab's screencast frames over its title and address. A hidden browser is
watchable through it, which is the point. It listens again when the tab is
reopened under it (`BrowserPage.opened`) and says so when the tab closes.

The card is also the user's hands on the page: back, forward and reload, a
Quit for the whole browser (every chat's tab with it — it is one process),
and the frame itself as a viewport. A pointer event is mapped from the drawn
frame to the page's CSS pixels (the frame's size is the viewport's) and sent
as `Input.dispatchMouseEvent`; the protocol counts a double click, so the card
does. Moves go one at a time, the newest waiting replacing any older, so a
fast mouse does not queue stale positions behind a slow socket. Every key goes
to the page while the viewport has focus — Tab and Escape included, which
would otherwise move focus or close the dialog. A synthesized key runs no
editing command on its own, so a shortcut names its own (`selectAll`, `copy`,
`undo`; `browser_input.dart`), and paste is the user's clipboard inserted as
text, the page's clipboard not being theirs. Copy and cut go the other way:
the page's selection (`selectedText`, a focused field's first) is put on the
user's clipboard, and the key still goes to the page, whose own handlers are
all an editor drawn on a canvas has.

A right click opens the card's own menu — Cut, Copy, Paste, Select all — and
does not reach the page: Chrome draws its context menu nowhere the screencast
shows. A held finger opens the same menu. A wheel is claimed through the
pointer-signal resolver and scaled to the page's pixels; a trackpad's two
fingers arrive as a pan-zoom, not a wheel, and are sent as one. A finger is
not a mouse: a tap clicks and a drag scrolls, since a drag sent as a mouse
would select text instead. None of it is gated or told to
the agent: the user is the one doing it, and the agent's next call reads the
page as the user left it. It acts only on an open tab — input never starts a
browser.

`BrowserPrompts`, the bar across the whole width above the row, draws the two
private paths of "Signing in" in `packages/entoli_core/lib/agent/tools/browser.md`. A
sign-in the agent asked for is `CredentialPanel`: the fields, obscured where the
agent said `secret`, with autocorrect and suggestions off, and Sign in and
Decline. What is typed lives in the panel's controllers and goes from them to
`submitCredentials`, cleared when the panel goes. A browser the agent hid is its
`reason` as a full-width button that opens the card, and the pill reads "hidden
from the agent" either way; the card has the "Hide from agent" toggle and, while
hidden, a band saying so with "Give back to agent".

An upload the user is to choose for is `UploadPanel`, over the sign-in panel's
place: "Choose file…" opens the platform's picker (`FilePicker`, several
files where the page's field takes several), Upload hands the paths to
`submitUpload`, Cancel cancels. **A message sent while one waits cancels it**, in the
composer's `onSend` before the send: what the user said instead is their
answer, the page's chooser is cancelled as a dismissed dialog would be, and
the agent's call says so.
