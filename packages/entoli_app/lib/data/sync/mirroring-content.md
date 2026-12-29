# Sync mirroring: records, attachments, artifacts and the plan

See `AGENTS.md` for the sync overview, and "Mirroring a chat" in `mirroring.md`
for the messages these ride on.

## A conversation does not fit in one frame

A data channel refuses a message past its negotiated maximum — 64KB on the
smallest peers — and a `conv.jsonl` of any age is far past it: the chats this
was first run against were 74KB, 256KB and 485KB, and every one of them
mirrored as an empty chat. `SecureChannel` answers that once, for every
message: one past `pieceBytes` (48KB) goes as consecutive frames with the
`continued` bit (0x80) in the leading byte of all but the last, and the far end
joins them before handing the message up — see "The framing layer" in
`AGENTS.md`. Above the framing only a snapshot's records are paged, 64 to a
`recordAppend`, so that the mirror can say how far it has got: `MirrorChat`
counts what it holds against `totalLines`, `PairedChats.loads` publishes the
percentage, and the strip says "Downloading" while the page shows a spinner
rather than an empty chat. The conversation itself is not redrawn until the
last page is here: each page would replay a log longer than the last. The
snapshot and every piece are queued in one go, so no append a turn makes
meanwhile lands between them. A project's library is one `projectPrompts`, and
a prompt's attachments ride inside it.

## Attachments

An attachment's bytes are requested by `resourceRequest{id}` and answered by a
run of `resourceChunk{id, bytesB64, done}` — base64 inside ordinary control
frames, 32KB of source bytes each — not for the frame limit, which the
framing takes care of, but so a file is never one base64 string at either end.
Correlation stays trivial and every frame rides the same secretstream as the
rest of the traffic. A resource that is not there
answers with an empty final chunk, so the asking side gets a null rather than a
hang.

**The other way, an attachment rides inside its prompt.** A mirror's `send`
puts each attachment's bytes in `promptSend`'s (or `chatStart`'s) `files`,
base64; the home device hands them to its own `LocalChatHost.send`, which
saves them under the chat as a local attachment would be. It used to send them
ahead as unrequested chunks, which needed a per-peer holding area, a way to
say some never came, and a cleanup for those never claimed — all for a case an
ordered, reliable channel does not have.

`SyncByteCache` holds what came back, bounded at 64MB of bytes rather than a
count of entries — an image-heavy conversation is where the megabytes are. It
belongs to `PairedChats` rather than to the page that shows them, so a mirror
being dropped takes its bytes with it. A drop stamps the chat or resource it
names, so a fetch that started before it puts nothing back.

**An artifact rides the same channel as one zip.** An artifact's files live
under the home device's `artifacts/`, so opening one on a mirror asks for a
synthetic resource name built from the artifact id under `.artifacts/` — a
name containing a `/`, which `resourceName` can never produce,
so a user attachment cannot land in the namespace by accident — and is
answered with `readArtifactZip`, the whole directory as one archive. No new
`SyncMessage`: old builds never ask, and a new build against an old peer gets
the empty-chunk "not there" answer. On the far side `unzipRemoteArtifact`
writes the zip to a temp directory and every platform viewer is the one the
local artifact already had. A re-publish invalidates the fetched zip the
moment its record lands: the mirror sees it as the record naming the
artifact again, drops the cache entry, and announces it on
`SyncHub.artifactRepublished`. `MirroredArtifacts` runs each artifact's open
and refresh in order: an announcement refetches an artifact that is mounted
on the local `ArtifactServer` and remounts it, bumping its revision so an open
page reloads; one that is not mounted is left for the next open to fetch. A
reconnect announces an artifact whose zip is missing from the cache again, so
a refresh that failed before the drop is retried.

**The plan rides it too, and is never cached.** A mirror's plan card and plan
page ask for `.plan/PLAN.md`, answered with the chat's `PLAN.md` read out of
the home device's workspace (`ChatRepository.readPlan`). Same reasoning as the
artifact: a `/` no attachment name can hold, no new `SyncMessage`, and an old
home device answers it as an attachment it does not have — null, which the
card says it could not read. Unlike an artifact it goes around
`SyncByteCache`: the file changes with every task ticked, and `planProvider`
asks again only when `planRevision` says it may have, so a cache would only
be a stale answer to a question asked because the old one was stale.
