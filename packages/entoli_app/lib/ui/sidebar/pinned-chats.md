# Pinned chats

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
chat settings page shows "This chat is pinned and cannot be temporary." above
the TTL field and disables it while `state.pinned` is set, so the user is told
rather than left to find the field gone. The chat page title bar shows a pin in
the slot the hourglass countdown takes on a temporary chat; the two are
mutually exclusive, since pinning clears the expiry.

Unpinning clears `pinned` and leaves the TTL override at `off`, so the chat
stays non-temporary and the field is enabled again with `Off` selected — the
user can re-enable temporary from there. Restoring the prior TTL state across a
pin/unpin was rejected: it is more state to track for a case nobody asked for,
and `off` is the honest answer for a chat that was just unpinned.
