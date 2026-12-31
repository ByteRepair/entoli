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
browser, done, temporary, pull requests, kept, mutable) — built from five
sources (`sidebar_sources.dart`): the repository's list and changes, the paired
devices' `RemoteChatEntry`s, the backend's running turns, the browser's open
tabs, and the backend's `chatActivities` (a prompt waiting on the user, and
the background jobs and sub-agents running). `sidebar_provider.dart` wires them and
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

See `pinned-chats.md` beside this file — the "Pinned" heading, why `pinned` is
on `ChatState`, and the rule that a pinned chat cannot be temporary.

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

See `chat-indicator.md` beside this file — what `SidebarChatIndicator` draws,
in order, and the green ball `SidebarData` keeps.

## A chat's pull requests

See `pull-requests.md` beside this file — the row badge, the three classes that
look them up, and how they are stored.

## A chat kept offline

A paired device's chat with a copy here has a badge at the end of its row,
before the hourglass of a temporary one. While that copy is in use the row is
not called offline, and its menu works. With the device away, its chats not
kept here leave the list (`SidebarData.project`, with the chat being read kept
until it is left), and its projects with none kept the switcher
(`openableRemotesProvider`). See "A chat kept offline" in
`packages/entoli_app/lib/data/sync/mirroring.md`.

## The combined project view

See `combined-project-view.md` beside this file — `ProjectListing`, the
selection's home, and the memories button.

## The project palette

See `project-palette.md` beside this file — what the palette lists, how a pick
runs, and the New Project page.
