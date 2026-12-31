# Sync mirroring: a chat kept offline

See `AGENTS.md` for the sync overview, and "Mirroring a chat" in `mirroring.md`
for the mirror a kept chat's copy sits beside.

## A chat kept offline

**A chat has one home device, and only that device merges.** A kept chat's
copy is an ordinary chat on disk, in an `OfflineProject`: one for each of the
home device's projects, which `AppConfig.projectDir` places at
`sync/offline/<device>/projects/<project>`, so the store, the room and the tools run it like any
other, while no list names it and no backup carries it. `OfflineCopies`
(`offline_copies.dart`) is the keeping device's half and `OfflineHome`
(`offline_home.dart`) the home's; `OfflineChats` is the two together, and both
reach the hub through `OfflineLink`.

**Which one the chat is, the mirror or the copy, is `OfflineCopies.inUse`**: the
copy while its device is away, and until what was done to it has been merged.
The hub's `RemoteChats` then answers null for it, so the repository reads and
writes the disk, and `RemoteChatEntry.local` has `deviceChatProvider`
(`packages/entoli_app/lib/app/devices/chat.dart`) say the same to the UI: a
`CopiedChat`, which runs here as a `LocalChat` does, rather than a
`MirroredChat`. Neither may be moved or shared here, which is `livesHere`. A
mirror opened with nothing held starts from what the copy shares with its home
(`OfflineCopies.sharedLog`, the first `lines` of its log), so following a kept
chat costs what was added since rather than the whole conversation again.

One exchange does everything: `copyRequest` carries what changed here since
the two last agreed, the home device fetches those files and merges them, and
`copyIndex` is the chat as it now has it, from which the copy takes what
differs. `copyStale` is the home saying to ask again. A lost answer is asked
for again, so every step is safe to repeat. Neither message is awaited in
`_dispatch`: both wait on the peer's chunks, behind them in the same queue. A
turn on either end is let finish first, and one that starts while a request is
out has it made again. A sub-agent's turn counts (`RemoteTurnDriver.isBusy`),
the background's too: it writes under the chat, which a copy taken meanwhile
would tear, so a long watcher in the background holds the copy back until it
ends or is stopped.

**While its files cross, the strip says how far they have got**
(`CopyTransfers`), in bytes: down to the keeping device, or back up from it.
A `copyIndex` gives the files' `sizes`, an optional field and so no protocol
bump; where it is missing, each file counts the same.

- **The log** crosses as the records past the line the two agree to, as a
  mirror's does; the hash of those before it goes along, and one that does not
  match has all of it sent.
- **The conversation** is `ChatMerge`; see "Merging two logs" in
  `packages/entoli_core/lib/model/conversation-log.md`.
- **The files** are `ChatFiles`: the chat's own, and its workspace less
  version control's directories. One changed on both sides is kept both ways,
  the copy's as `name (conflict <hash>)`. An execute bit does not cross.
- **The settings**, the chat's and its project's, cross as the `everyDevice`
  fields of their documents, key by key with the stamp each last changed at
  (`ChatRepository.metaFields`/`mergeMeta` and `projectFields`/
  `mergeProjectSettings`): the later change wins and, on the same instant, the
  home device's stands. A `thisDevice` key — what commands may touch, the
  sandbox, the approval mode — is not offered, so it stays each device's own.
  The project's settings page writes the copy's while that device is away.
- **A project's instructions** are its home's, taken whole with each
  `copyIndex`: what a copy does to them is gone at the next.
- **What else a project has** does not cross: its skills and agents, and its
  memories, which a copy keeping its own starts empty. A copy's turns are told
  so, and what else is missing, by `offline-copy.md` (`offlineCopyNote`), and
  are not offered the trigger tools, whose triggers would fire here.
- **A file home cannot write** (`copyIndex.refused`) stays the copy's alone
  until it changes, and holds nothing else up. A copy with one is not dropped
  where the chat is no longer to be kept, or has moved.
- **A chat with the id of one of this device's own**, as after restoring the
  other's backup, is not kept.
- **A chat moved to another project** there is kept anew in that one's.
- **A deletion** on either side is the chat's, whatever the other added; one
  made here while the home was away is kept in the ledger until it has heard.

A chat is kept where its `keepOffline` says so; unset, where the keeping
device's `keepChatsOffline` does and it comes to 50 MB or less, which the home
device, having the files, is the one to check.

A built-in project says whether its chats are kept (`keepsOffline`): not
Anonymous's. A data channel holding
16 MB unsent is closed by libwebrtc, which is why `ByteRtcChannel` waits for
it to drain.
