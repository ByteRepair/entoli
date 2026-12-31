# A chat that is running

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
- the chat's browser tab is open here: a spinner with a planet emoji in its
  centre (`SidebarChatMeta.browser`);
- a turn is running: a plain spinner;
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
