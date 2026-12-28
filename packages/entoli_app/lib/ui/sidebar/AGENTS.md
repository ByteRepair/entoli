# The sidebar's list

Chats sit under a heading — Today, Yesterday, Previous 7 days, Previous 30 days,
then the month, with the year on it where that is not this one. Each row was a
title over its own timestamp, which is a date the reader has to compare against
eleven others to place; the heading places all of them at once, and the row is
the title and nothing else.

The sidebar is a view over `SidebarData`
(`packages/entoli_app/lib/app/sidebar/sidebar_data.dart`). It is the sidebar's
read model (see "The app layer's surfaces" in
`packages/entoli_app/lib/app/AGENTS.md`): one `SidebarChat` per chat — the
synced `ChatState` beside its `SidebarChatMeta` (running, waiting, background,
done, temporary, pull requests, kept, mutable) — built from four sources
(`sidebar_sources.dart`): the repository's list and changes, the paired
devices' `RemoteChatEntry`s, the backend's running turns and browser tabs, and
the backend's `chatActivities` (a prompt waiting on the user, and the
background jobs and sub-agents running). `sidebar_provider.dart` wires them and
`SidebarData` subscribes to them itself. The view is handed the reference and
reads it; selection, search and the rest of the UI state stay in the view.
`SidebarChat` and `SidebarProject` (`sidebar_chat.dart`, `sidebar_project.dart`)
are plain data; a change replaces the item and notifies.

`SidebarProject.sections` is the whole of the date grouping, in
`packages/entoli_app/lib/app/sidebar/sidebar_project.dart`, away from the widget
so the boundaries can be tested at a date of the test's choosing — `now` is a
parameter for that reason. It takes the headings in the order the chats come in
rather than ranking them, which is sound because the list is sorted newest first:
from there a chat can only ever land in the group it is already in or one further
down. Days are counted on a UTC calendar, since a local day either side of a
clock change is 23 or 25 hours and yesterday would round to today.

**Search reads the titles and nothing else.** Searching what was *said* means
reading every `conv.jsonl` off disk on every keystroke; the titles are already
in memory, being what the list draws. What is matched is the title as shown, so
a chat the title model never named is found under `(untitled)`. The field is
there whenever the project has chats in it — it goes with them, not with the
results, or a search that matched nothing would take away the only way to undo
itself.

The field has no clear button of its own. The round button at its end is new
chat while the field is empty and clear once it holds anything, so the row's
one button is always the thing the user most likely wants next. An empty
project has no field and keeps the button, being where its first chat is made.
It is the same on Apple's platforms: a compose glyph in the header put new chat
apart from the list it adds to.

The query is a `ValueNotifier` the list listens to rather than `setState` on the
sidebar: a keystroke changes the list, and the project switcher above it has no
business rebuilding to answer one. It holds the *text* rather than the field's
`TextEditingController`, which is a `ValueListenable` and would have done — its
value is the text and the caret together, so moving the caret in the search box
would regroup the whole list for nothing. Same reason `Composer` keeps
`_canSend`.

Switching projects clears it, for the reason switching clears the selected chat:
the list the query was written against has just been replaced, and kept it would
answer a project the user has only just arrived in with "nothing matches".

## The slide

The list is one flat `SlidingList` over headings and families rather than a
sliver per group: each entry carries a key — a heading its text, a family its
chat's id — so a chat that changes date group keeps its element.
`SidebarData` applies the repository's `StateChanged`, `Moved`, `Deleted` and
`ProjectsChanged` events to its items; `StateChanged` is what a turn opening
writes when it stamps the chat's `updatedAt`, which brings a chat back to the
top after a message. `Appended` is deliberately not heard: a reply streams log
records many times a second and none of them is drawn in the list. No writer
invalidates the list; the same events drive `ChatList` for its other readers.

When the order of the rows that stayed changes, a row is painted at its old
place and slides to the new one over 220ms, easing out, and takes no time where
the platform asks for no animation. Rows that only came or went are not a
reorder: what is left is in the order it was, so a filter snaps. Only the frame
the new order is laid out in slides: `_OrderMotion` closes it after that frame,
so a row scrolled into view later snaps rather than flying in from an offset it
last held on screen.

A row is the sliver's own child — the delegate's repaint boundary and
`IndexedSemantics` sit inside it — so hit testing answers to where the row is
drawn rather than where it was laid out, and its render object is a repaint
boundary of its own so a slide redraws the one row. It reads its own
`layoutOffset` in `paint`, and `didUpdateWidget` marks it needing paint only
when its index changed, because a reorder can leave the sliver's extent
unchanged and so leave the moved row unpainted.

## Projects

The sidebar shows one project at a time. `SidebarData` holds every chat in every
project (read from the store once, then kept current), and `SidebarData.project`
gives the shown one's chats, on whichever device. The selection is
`selectedProjectProvider`, where a new chat goes unless the new-chat screen
picked another device's copy of the same project (`NewChatSession.place`).
Switching projects clears the selected chat, no longer in the list.

## Sub-sessions

A chat the agent started with `start_session` (see "Sub-sessions" in
`packages/entoli_core/lib/agent/subagents.md`) is drawn inside the row of the
chat that started it: the two in one outlined card, the sub-sessions a step
in, newest first. A hairline rather than paper's lift, since what is picked
inside is the slip and a lifted thing holds no second lift. `SidebarProject`
gathers them, off `ChatState.parent`; the family is dated by whatever in it
changed last, so a sub-session at work keeps its parent near the top. One
whose parent is not in the list — deleted, or in another project — stands as
a row of its own, rather than vanishing.

Search goes through the families: a parent whose title matches keeps all its
sub-sessions, and one that does not is shown for the sub-sessions that do.

## Pinned chats

A chat can be pinned from its sidebar context menu. Pinned chats sit under a
"Pinned" heading ahead of every date group, newest first among themselves, and
a single pinned chat still gets the heading — the pin is a fact the user set,
not a date the reader has to place. `SidebarProject.sections` partitions on
`ChatState.pinned` before it groups by date, so the pinned group is always
drawn first and the date groups follow in the order they were already in.

`pinned` lives on `ChatState` rather than `ChatMeta` for the same reason
`tempTtlExpiresAt` does: the sidebar holds `SidebarChat`s over `ChatState` and
reads the flag off them without loading `meta.json` per chat per refresh. Pinning is not
a setting override — it is a state of the chat, like the TTL anchor — so it
belongs beside it.

**A pinned chat cannot be temporary.** `ChatRepository.pinChat` clears the
TTL anchor and sets the chat's `meta.tempChatTtl` override to `off` in the same
write, the way `keepExpiredChat` does — so `saveState`'s TTL resolution keeps
the chat non-temporary even if the app or project default later widens. The
chat settings page replaces the TTL combobox with "This chat is pinned and
cannot be temporary" while `state.pinned` is set, so the user is told rather
than left to find the field gone. The chat page title bar shows a pin in the
slot the hourglass countdown takes on a temporary chat; the two are mutually
exclusive, since pinning clears the expiry.

Unpinning clears `pinned` and leaves the TTL override at `off`, so the chat
stays non-temporary and the combobox returns with `Off` selected — the user
can re-enable temporary from there. Restoring the prior TTL state across a
pin/unpin was rejected: it is more state to track for a case nobody asked for,
and `off` is the honest answer for a chat that was just unpinned.

## The bottom block

Marketplace and Settings are the tiles under the list: plain `ListTile`s that
open their pages, the profile being Settings' first category; see
`packages/entoli_app/lib/app/marketplace/AGENTS.md` for what Marketplace's opens
onto. New chat is the round button beside the search field, above.

Where the menu bar is always on screen — macOS, `menuBarAlwaysShown` — the
app menu holds Marketplace and Settings and the tiles are not drawn,
so nothing is under the list. iPadOS keeps the tiles: its menu bar hides until
asked for and is not there at all without a pointer. See "The app's commands"
in `packages/entoli_app/lib/ui/AGENTS.md`.

## A chat's row menu

A right-click, a held finger, a screen reader's long press or the Menu key opens
the menu — the chat's pull requests, then Pin, Rename, Move, Share, Delete,
`_ChatTile._items` — and runs the same `chat_actions.dart` functions the Chat
menu runs on the open chat. A paired
device's chat leaves out what `onPairedChat`
(`packages/entoli_app/lib/app/app_items.dart`) says it cannot have here, Move
and Share, the same answer the menus, keys and its settings page take. The
gestures are `ContextMenuRegion`'s (see the core's `view/widgets/AGENTS.md`);
there is no ⋮ button, which took room from every title for what they already
reach.

## A chat that is running

The leading slot of a chat's row is `SidebarChatIndicator`
(`chat_indicator.dart`), a view over `SidebarChatMeta`, which `SidebarData`
builds from the backend's `runningTurns`, the browser's open tabs and the
backend's `chatActivities` — and for a mirror from `RemoteChatEntry.running`,
the home device's turn state. What it draws, in order of precedence:

- an approval or question waits on the user, with background work still
  running: a spinner with `?` in its centre;
- an approval or question waits on the user: a question mark;
- background jobs or sub-agents run, including alongside a turn: a spinner
  with their count in its centre. `ChatActivity.background` is the chat's
  non-blocking jobs plus the sub-agent turns running for it; one waiting for a
  slot is not counted;
- a turn (or browser tab) is running: a plain spinner;
- the chat finished its last piece of work since it was last opened: a green
  ball (`SidebarChatMeta.done`);
- otherwise the slot is empty.

The slot is reserved whether or not anything is in it, so a turn starting or
ending never moves the title; the docked sidebar is `sidebarWidth` wide to make
up the room.

**The green ball is the view model's.** The backend forgets a finished task
the moment it ends, so `SidebarData` keeps the chats that finished since they
were last opened: a chat that stops being busy for reasons other than being
the one on screen is marked done, and selecting it (`opened`, from
`selectedChatIdProvider`) clears the mark. Starting work again clears it too.
A chat that finishes while on screen earns no mark.

## A chat's pull requests

The badge at the end of a row, ahead of the offline and temporary ones, says
the chat's work is in a pull request: green while one is open, purple once all
that are not closed are merged, grey where every one was closed unmerged, with
how many there are. The row menu lists them above its commands, and picking one
opens its page.

**The app looks them up; the agent does not report them.** An agent forgets to,
and most merges happen on the host after its turn is over. Three classes do it,
one job each:

- `GitHubCli` (`packages/entoli_app/lib/data/pull_requests/`) asks `gh`, so a
  desktop with it installed and signed in has them and nothing else does. A
  branch with no PR of its own is asked about by the commit a worktree has
  checked out, and only a PR whose head is that commit claims it, so a review
  checkout named for the review still finds its PR while a base commit claims
  none.
- `PullRequestFinder`, beside it, knows which to ask about: the branch of each
  worktree in the chat's workspace (see "Project folder" in
  `packages/entoli_app/lib/ui/settings/AGENTS.md`), or its head commit where
  that branch is a local alias, and by address those found before whose
  worktree is gone or on another branch. A worktree more than five directories
  down is not looked for, a workspace being free to hold a whole dependency
  tree.
- `PullRequestWatch` (`packages/entoli_app/lib/app/pull_request_watch.dart`)
  knows when: as a turn starts, for what was merged since the last one, as it
  ends, for what it opened, as a chat is opened once thirty seconds have passed
  since its last lookup, and every three minutes for the five most recently
  updated chats. One chat is looked up at a time.

They are on `ChatState` for the reason `pinned` is, and reach a paired device
with it. `ChatRepository.setPullRequests` is their only writer: `saveState`
keeps what is on disk, as it does a title, or a turn opening from the copy its
room holds would undo the last lookup.

## A chat kept offline

A paired device's chat with a copy here has a badge at the end of its row,
before the hourglass of a temporary one. While that copy is in use the row is
not called offline, and its menu works. With the device away, its chats not
kept here leave the list (`SidebarData.project`, with the chat being read kept
until it is left), and its projects with none kept the switcher
(`openableRemotesProvider`). See "A chat kept offline" in
`packages/entoli_app/lib/data/sync/mirroring.md`.

## The combined project view

Settings > General > Combined project view, on by default, makes a project of
one name one project across this device and the paired ones: one badge for it
on the start page with no line per device, one row for it in the switcher, and
every device's chats of it in one sidebar list. Off, each device's projects are
listed apart under it, as the sections around this one describe.

It is `ProjectListing` (`packages/entoli_app/lib/app/project_groups.dart`) and
nothing else: the start page, the switcher and the sidebar read its
`ProjectGroup`s, and only how it groups depends on the setting: one subclass
per view. A group is selected by its `home`, this device's project where there
is one, so a new chat in it is made here unless another of the group's places
was picked on the new-chat screen (`NewChatSession.place`, session state since
this view holds the selection to the home); a name only a paired device has is
that device's. `placeSelectedProjectProvider` holds the selection to that,
whatever set it. The copies on the other devices keep their own settings and
memories, so those two buttons beside the switcher are a menu of the devices
where the group is on several.

The memories button follows the shown project's memory setting: **Own** opens
that project's own store, **Shared** opens its device's default project's store
(the one its turns read), and **Off** leaves the button out altogether, as a
built-in with no memory does.

## The project palette

The switcher at the top of the sidebar opens `project_palette.dart`, and so does
Ctrl+K (Cmd+K on Apple's platforms). It is the whole screen below `compactWidth`
and a box in the middle above it, moving between the two as the window is
resized — `openPalette`
(`packages/entoli_app/lib/ui/widgets/palette_drawer.dart`), a `DrawerRoute` on
the centre anchor, which the share dialog is framed in too. The default project
and the built-ins sit above a rule, the user's projects below it, other devices'
projects under their own heading; each row is a spinner slot, the icon, the name
and its chat count. Below another rule are the chats of every project, the
paired devices' included whichever way projects are listed, each tagged with
its own: running ones first, then by when each was last touched.
Typing narrows both, projects by name and chats by title, the chats kept in the
same order. It reads the same `SidebarData` as the sidebar, so a project's count
and running dot agree with the list behind it. Picking a chat switches to its
project first, since the sidebar lists one project and would otherwise deny the
chat on screen.

A pick is returned to the opener rather than run in the palette: the palette's
ref is disposed by then, and the drawer a picked chat closes is the opener's.
The shortcut is a `HardwareKeyboard` handler in `AppShell` rather than a
`Shortcuts` widget, which hears nothing once focus has fallen back to the
route's scope above it. It is `Destination.switchProject` — see "The app's
commands" in `packages/entoli_app/lib/ui/AGENTS.md`. Deleting a project is on
its settings page alone.

New Project makes the project on the device the sidebar is showing, a paired
one included, from a page — name, description, the Omada switch, and under it
the project folder where this device's shell offers one — opened as a
palette of its own over the list rather than in its place, so back, Esc, the
system back key and iOS's edge swipe all return to the list with nothing
vetoing a pop: a page that refuses one loses the swipe outright. A blank
description is left unset, which is the default question; an empty string
would be a project that asks nothing. Create is the one pick run in the
palette: it waits there, spinning, until the project is made — on a paired
device, until that device lists it — and the palette closes after, or says it
could not be made.

The rows, the list they make, the New Project button and the new-project
page's controls carry the tutorial's anchors (`ui/anchor_ids.dart`), so a step
can point at any of them without the palette knowing the steps. So do the
switcher itself, the workspace, memories and settings buttons beside it, and
the project settings page — its body and its Delete Project button. The page
lays its rows out whole rather than lazily, so the delete button below the fold
is there to point at. The new-project page publishes whether the typed name is
one a project can be made with (`NewProjectNamed`), for what sits under it and
for the Create button alike.
