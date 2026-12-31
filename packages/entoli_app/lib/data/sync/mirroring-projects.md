# Sync mirroring: a paired device's projects

See `AGENTS.md` for the sync overview, and "Mirroring a chat" in `mirroring.md`.

## A paired device's projects in the switcher

**A paired device's projects are in the project switcher**, named
`Device · project` — and a device's default project is the device's name
alone, since the local default has no name either and this would be the one
place in the app that invented one. Picking one lists that device's chats in
that project, headed as this device's are from the home device's `updatedAt` in
the `ChatState`.

**A project is a `ProjectRef`: a device and a name, the device null for this
one.** `work` on a laptop and `work` on a phone are different directories that
happen to share a name; folding them into one entry would put two
conversations under a heading that is true of neither. `selectedProjectProvider`
holds one, so there is one selection rather than a local one and a remote one
beside it, and it is where a new chat goes on whichever device that is, unless
the new-chat screen chose another device's copy of the same project
(`NewChatSession.place`). Paths
are still built from the name alone, and only for this device's: `AppConfig`
and the other `String? project` parameters are about this disk, and nothing
remote ever becomes one.

What can be read and done in a project is `Project`
(`packages/entoli_app/lib/app/devices/`), a `LocalProject` or a `PeerProject`,
over the `Device` it is on. `projectProvider(ref)` is the one place that asks
which device, so a page is written once against `Project` and asks it what it
can do.

The welcome and `chatsChanged` name the home device's projects (`projects`,
the user's; the default and the built-ins are on every device), so a connected
device offers all of them whether or not anything of it is mirrored, and which run
Omada there (`omadaProjects`), so a paired device's badge is styled by its own
answer rather than by a local project that shares the name. A project made or
deleted is a `ProjectsChanged` from the repository, which sends the list again;
a deletion's chats leave in that list rather than as a `chatDeleted` each.

## A paired device's project, while it is open

**Streamed, not cached.** `remoteProjectProvider(ref)` follows a project
(`projectOpen`) while something watches it and closes it when the last watcher
goes, taking what it read with it. The project's settings are its
`projectSettings` document, which crosses as every document does, a
`dataOffer` (`settings.md`), and is kept in this device's store at that
device's origin, outliving the follow. Each time the home device offers it, on
open and on every change, a `projectSnapshot` follows, carrying only what is
not a settings document: whether its picked driver enforces the sandbox
(`PairedProjects._send`). `RemoteTurnDriver` sends both again for
`servedProjects` when the project's settings, the app settings or the sandbox
answer change, the way it listens to controllers for `servedChats`; the
follower's `PairedProjects` holds the answer in its `RemoteProject`. The
sandbox answer is an optional field rather than a new arm, so it needs no
protocol bump: an older build ignores it and sends none, and a project whose
device said nothing keeps its sandbox controls, as before. A page waits on
`Project.loaded` and draws a spinner until the first snapshot lands, unless
`Project.gone` says the device's listing no longer names the project:
the listing is what answers for a project deleted there, open or not, so a
refused `projectOpen` needs no reply of its own.

**The same page, either device.** `Project.settings` is
`projectSettingsProvider` for this device's and
`RemoteProjectSettingsNotifier` for a paired one's — the same setters, each
written at that device's origin as a `dataWrite` and waited on for its reply;
one refused or unanswered puts the value back and throws `RemoteWriteFailed`,
which the page shows — and `Project.appSettings` is what the rows inherit
from: that device's own app settings, read at its origin.
The home end of a write is `SettingsSync._applyWrite`, landing in the
project's document turn (`ChatRepository.inDocumentTurn`); the hub then
reports the project and re-anchors its TTLs where `tempChatTtl` moved
(`SyncHub._documentWritten`). The path, the workspace and the instructions
are left off a paired device's page: they are files there, and nothing here
reads them.

**Its skills and agents come with it, apart.** The project's resolved library,
bodies included, follows the first snapshot as one `projectPrompts`, and is
sent again only when the library changes: a settings write is a few hundred
bytes, not the default project's hundred-odd kilobytes of skills. A peer's
project sends go through one queue (`PairedProjects._inOrder`), so a create's
or delete's reply goes out behind the snapshot it set off.
`Project.library` is
`promptLibraryProvider` here and the followed project's library there, so the
composer's `/` and `@` offer the paired device's set and only that; the field
holds the project followed while it is up, so the menu is there when `/` is
typed. What a message names is still resolved where the turn runs, on the home
device, from its own copy. The pages list a paired device's entries and stop:
the view page and Export read the files, and importing or editing one is not
routed.

**Its memories are asked for, not held.** `Project.memories` is a
`MemoryStore` here and `SyncHub.memoriesOf` there, which sends each read or
change as a `memoryCall` and returns the entries of the `reply` that answers
it — the list after a change, the matches for a search. Nothing is kept between calls; the
page keeps what it last drew while the device is away, frozen, and reads again
when it is back.

**Away is frozen, back is read again.** With the device gone the page keeps
what it last had under an offline strip, its rows absorbed; a reconnect's
welcome opens every followed project again rather than trusting what is held.
A project gone from the device's list is dropped.

**Starting a chat there.** `chatStart` asks the home device to make one in the
project with the new-chat screen's settings (`meta`, whole: the home device
keeps the `everyDevice` keys and its own for the rest) and take
the first prompt;
it lists the new
chat before its `reply`, and messages from one peer arrive in
order, so the mirror is there to open by the time the id is. The new-chat
screen shows a spinner until then and the chat page its own until the
snapshot lands. Its badges, settings and voice are left off for a paired
device's project, since they name this device's projects and models; its
starters are that device's library.

`remoteChatsProvider` bridges the hub's `ValueNotifier` into Riverpod, and is
deliberately separate from `chatListProvider`, which reads the local store and
stays sync-unaware. Two sources of truth; the sidebar's `SidebarData` reads both
through its sources (`sidebar_sources.dart`) into its one `SidebarChat` per
chat, a mirror's `running` coming off its `RemoteChatEntry`.
