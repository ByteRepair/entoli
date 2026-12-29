# The scrolling list

See `AGENTS.md` for the section index.

## The scrolling list

**The scrolling list is `ConversationView`** (`conversation_view.dart`):
the list, the rail, the glides, jump to latest and the turn's follow, below. It
reads the chat's view state from the host (`TranscriptHost.view`, which in the
app picks the mirror's controller for a mirrored chat) and is handed how to draw
a message and what sits under it — the composer here, nothing in the shared-chat
viewer — so both draw one conversation and neither keeps a copy of the
scrolling. A link tapped in model-written markdown opens through
`linkOpenerProvider` (`openMarkdownLink`), which both hosts bind. Sending calls
its `follow()`.

**The chapter rail** (`ChapterRail`) is a tick per prompt in the margin right of
the column, the one being read picked out, the first line of each on hover. It
is laid over the margin rather than beside the column, so the column stays
centred whether it is there or not, and it is drawn only where the margin has
room for it — `ReadableColumn`'s `side` — from the first prompt on: a lone tick
still says where the conversation starts. Where there is no room it is in an
`EdgeDrawer`, a strip swiped in from the right edge, or brought by the chat
page's Chapters button, that stays while its ticks are
pressed, each saying its prompt's first line as a hover would; a press there
waits to be told from the swipe that closes it. A command the user ran is a
chapter as well, its tooltip the `!` line as typed, since it is something they
did there. A chapter is a prompt and the turn under it, so a branch anywhere in
that turn — an edit at the prompt, a regenerate under it — puts a fork beside its
tick (`chaptersOf`, off `Chat.branches`). A steer is a chapter too, with a tick
of its own: it is something the user said, and a long steered turn would
otherwise be one tick with every steer in it. It has no row of its own — it is a
part of the reply — so a `Chapter` carries the `row` it is in as well as its
`id`, and going to one goes to the reply's row and then to the steer's bubble,
keyed through `MessageBubble.steerKey`. What it draws is fed from the chat's
view state, not assigned while the page builds: a `listenManual` with
`fireImmediately` hands it the chat as loaded, then every change — a turn, a
deletion, a thread switched — and restarts when the chat changes, since
`ConversationView` is not keyed per chat and its state outlives a switch. The
tooltip is the prompt's first line, cut at fifty characters. **A press selects,
not a tap**, and so does every move while pressed, so dragging a mouse or a
finger along the rail scrubs the conversation prompt by prompt; a scrub jumps
where a press glides. That is one `Listener` over the whole rail finding the
tick by height, not a handler per tick — a pointer stays with what it went down
on, so a tick's own handler never hears the drag reach the next. The rail does
not scroll, since a drag on it is a scrub; its ticks close up instead when there
are more than fit. Which one is being read is the last prompt at or above the
top of the view, read after the frame rather than in the scroll listener: a jump
reports before the list has laid out the rows it moved to. Going to one detaches
the turn's follow, since no gesture said so.

**The list is a `SuperListView`** (`super_sliver_list`), not a `ListView`. A
`ListView` sizes itself from the rows on screen, so its extent changed with
every row scrolled in: the scrollbar thumb resized and jittered, and the offset
corrections near the top showed as jumps. The `ListController` keeps an extent
per row, measured once a row is laid out, and `_MeasureAll` measures every row
up front, a frame's budget at a time, for conversations short enough that it
matters. Going to an unbuilt prompt used to jump to a one-height-per-row guess
and animate from there, which could land below the view and run back up;
`_glideTo` instead lerps from where the view is to the sum of the extents above
the row, read again on every tick as rows are measured on the way, and lands
with `jumpToItem`. One `AnimationController` drives every glide, so a second
press takes over the first, and a pointer down or wheel on the list stops it. A
row laid out at a height other than the one measured for it moves the view under
the glide, and the glide carries that move rather than undoing it on the next
tick. Landing on a steer whose bubble is built goes straight to it: going by the
reply's row first showed the reply's top for a frame. A glide's aim is read
afresh on every tick, and an aim that comes to rest on something else — a
find's row becoming its occurrence once the list has built the row — changes
course from where the view is over a leg of its own, so the move bends onto
the occurrence rather than stopping at the row's top and starting a second
one. The clock is unbounded and counts the seconds the move has run, so a leg
is given the time its own distance wants: the first eases in and out, one
taking over mid-move adds its own time to the same run and eases out from the
speed the view already has, rather than spending what was left of the first
leg's and snapping the rest of the way.

A chat opens at its latest message. `_settleAtBottom` jumps and then jumps again
until the extent stops moving: a builder lays out only what shows, so the extent
any one frame reports is an estimate and a single jump lands short of the end.
A hand on the list ends the settle, and so does a step the reader asked for
(`_moves`): a settle still going after a find jumped to the end every frame and
the match never came into view. **Jump to latest goes through it too**, after
its glide — the extent it read when the button was pressed was that same
estimate, so on its own the button
left the reader a little above the last message, by an amount that depended on
how tall the messages happened to be. Not `reverse: true`, which would land at
the end exactly and for free — in a reversed viewport the offsets of older
messages shift as the newest one grows, so a reader scrolled up during a turn
would watch the text move.

A turn follows itself only while the reader has not scrolled away from it —
`ScrollFollow` (see `packages/entoli_core/lib/view/widgets/AGENTS.md`), not a
position test. The old test was per tick: every delta arriving while the reader
dragged back through a turn pulled the view down again, so a scroll up inside
`_slack` snapped back more often than it stayed. Now any gesture toward the
older messages detaches — however small, however near the end it stops — and
reaching the end again by any means attaches. Outside the follow the list is
left alone — the offsets of earlier messages do not move as the last one grows,
so reading back through a turn is undisturbed — and a button appears to go back
down. Its own `_slack` decides only the button: it turns up once the view is
past 200px off the end. Both edges are `ValueNotifier`s, since a `setState`
mid-drag would rebuild every visible bubble to swap a title or a button.

Sending attaches, wherever the reader had scrolled to: what they said is the
latest. The viewport shrinking — the keyboard coming up — keeps a following list
at its end rather than leaving the end under the keys. And a touch drag toward
the older messages drops focus, which takes a soft keyboard down
(`KeyboardDismissOnScrollBack`); a wheel or a trackpad does not, so a desktop's
composer keeps its caret. The new-chat screen has no list to drag, and iOS's
keyboard no key to hide it, so a touch tap or a swipe down in its empty space
does the same (`KeyboardDismissOnTouch`).

**A find's matches are painted behind the words that were said**, and how a
step lands on an occurrence, are in `find-highlight.md` beside this file.
