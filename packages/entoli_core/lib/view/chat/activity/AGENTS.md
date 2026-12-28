# The activity labels, and their drawers

The detail behind "Thinking and tool runs" in `../AGENTS.md`: how a turn's
activities are drawn above a reply — the label, the run that folds behind one
toggle, the drawer a label opens and what streams into it. The drawing is in
this directory: `label.dart` (the label and `ActivityGroup`), `card.dart`
(`ActivitySource`, `ActivityCard`, `showActivityCard`), `nodes.dart` (each
node's widget and a thought's tail), `glyphs.dart`, `section_body.dart` (a
drawer's sections) and `activity.dart`, the one node widget. Read it when
changing a label, the collapse or a drawer.

## The run that folds

A run of two or more non-important activities collapses behind a single centered
"Expand activities" toggle (`ActivityGroup`), default collapsed; the run
unfolds beneath it and folds away the way a workspace folder does (`Unfold`),
its chevron turning over. What is
important and so stays visible, breaking a run, is what an activity's
`important` says — an artifact or skill card, an `ask_user` question, the plan
put to the user, a permission answered, an instruction read (the first reach of
an `AGENTS.md`, rare by construction, once per file), the thinking block being
written — and, for every kind, a run that failed and the call the live turn is
on. Text, errors and files are not labels and break a run too. A lone label is
left where it is — a toggle for one label is noise. The decision is per-part in
`_rows` (buffer into a pending run, flush at any break), and the length check
lives at flush time so a run is never half-collapsed. State is per-run and
in-memory: `ValueKey`ed on the run's first part index so a per-delta rebuild
keeps the same expanded/collapsed state, but a reload starts collapsed the way
every fresh view does.

## The label

**A label is muted, not small.** Body-sized type in `onSurfaceVariant` — or
`Edition.warning` when it warns and `colorScheme.error` when it failed — no
weight, a 16pt icon and a faint chevron saying it opens, on a 34dp row: the
12pt label tier on a compact button read as squeezed against the reply, and
the colour and weight alone are enough to keep a label quieter than anything
said. One line, ellipsised — the label names what happened, the drawer says it.

**A thought streams where it is being written.** While a block is live its
last few lines run under the "Thinking…" label, faded at the top, and go when
it closes. Only the tail is laid out, since that is all that is shown and the
whole message rebuilds per delta.

## The drawer

The drawer opens at six tenths of the screen and grows with what is in it to the
whole of it; sized to its content alone, a one-line output was a strip at the
bottom of the window. On a wide window it is 960 wide rather than
Material's 640. It is a route, so the back key closes it and nothing had to be
written for that. It is drawn after the app's dialogs — their surface, a
headline title, a status line under it, actions beside the close button, and
output in code blocks (`codeBlockDecoration`) — while keeping a drawer's layout
of labelled sections, since it is swiped or tapped away where a dialog is not.
`ActivityCard` is that drawing, whoever feeds it: a thinking block's drawer and
every run's. A `bash` drawer sets the command apart as a `!` message is, keeps
what else the call was given as its Arguments, and says the exit code in the
status line.

## A drawer that streams

**And it streams.** A label is the wrong thing to hold an open drawer's
content: it is rebuilt per delta, folded into a collapsed run when its block
closes, and gone when the list scrolls past it. So the chat page puts an
`ActivitySource` above each message — a `select` of the chat's own view state
down to that message, its running command's output and whether a turn runs —
and a label hands the drawer a `follow` that re-reads its part from it: a
thinking block by its index, a tool run by its call id. While what it follows
is live the drawer says so beside its title, ends in a caret, and keeps to
the end the way the conversation does (`ScrollFollow`); a running `bash`
shows what it has printed so far as its output. With no source above — a
bubble pumped alone — the drawer is what it was opened with.

## A task drawer's transcript

**A `task` drawer draws the sub-agent's own transcript** under the prompt, as
a `MessageBubble` — the same labels a reply has, opening drawers of their own.
`subAgentTranscriptProvider` follows it off the repository, or off the hub for
a mirrored chat, the way `chatViewProvider` picks its controller; it lives as
long as the drawer is open. The bubble sits under its own `ActivitySource`
(`subAgentLiveProvider`), so a label inside follows the sub-agent rather than
the parent's reply. It is live while the transcript's log is open and its chat
runs a turn, since a log left open by a killed process is not a run going on.
Where there is no transcript the drawer shows what the call returned instead.
