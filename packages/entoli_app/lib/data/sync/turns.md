# Sync turn notes

See `AGENTS.md` for the sync overview and the protocol.

## Driving a turn from the other end

**Nothing about a turn ever moves.** A prompt typed on a mirror is *run* on the
chat's home device, by the same `LocalChatHost` a locally typed one goes
through — same model, same workspace, same log, and the reply comes back as the
ordinary record stream that was already mirroring. What crosses the wire is the
asking and the answering. The commands stay where the files are, which is the
whole reason the chat has a home device at all.

**There is no lock.** A paired device is the user's own, so any device
following a chat may drive it: every arm that drives a turn — `promptSend`,
`turnResume`, `turnAbort`, `approvalRespond`, `questionsRespond`, the
edit verbs and `cardState`, a dynamic card's move — is taken at the home device from a peer that has the chat open
(`_follows`, its subscription) and dropped from one that does not, since an id
it was never shown names nothing to drive. There was a control lock, one
holder at a time with Take control and Hand back; it guarded nothing a paired
device is not already trusted with, and only made a mirror press a button
before typing.

**The turn-scoped state is its own message.** Whether a turn is running, what
it is waiting to be allowed, what it is waiting to be told, the line the
spinner is on: none of that is in `conv.jsonl`, so `turnState` carries the lot
on every change. Whole rather than a diff — it is small, and a diff would be a
second account of what is pending. It travels as one `SyncTurnState` from
the room's publisher to `MirrorChat.turn`, so a new field is a protocol edit
and a read, not a copy through every layer between. An `ask_user` travels as `SyncAsk{id,
argumentsJson}` and the mirror rebuilds the questions with the same
`askQuestionsFrom` the home device used, so the panel is the model's own words
rather than a second encoding of them. `AskRequest.argumentsJson` exists for
that and nothing else reads it.

The chat's sub-agents at work ride on `turnState` too (`subAgents`, a list of
`RunningSubAgent`), since a background one outlives the turn and is no more in
`conv.jsonl` than the spinner is; a mirror draws them in its strip as the home
device does. Both made the protocol 13.

**The steered says and the calls' controls made the protocol 16.** A say
steering the turn is not on the log until read, so the tray's rows travel with
the turn state (`steering`: `SyncSteering{id, text}`), and a mirror's tray
offers the same verbs the home device's does: `steerNow{chatId, messageId}`
reads one now, `callStop{chatId, callId}` stops the call the turn is waiting
on — a command or a sub-agent, which is `subAgentStop` folded in — and
`callBackground{chatId, callId}` lets it run on. The commands a turn waits on
are in the turn state too (`calls`: the blocking jobs' call ids), since a
mirror has no jobs of its own to read them from. The home device serves them
through the call's `CallControls` in its room's view (`ChatViewState.actions`),
the object its own card acts through.

**A compaction's hold rides on the turn state too** (`compacting`), so a mirror draws a
compaction with no turn running as the home device does, rather than read it
off the status line, which a turn may say anything on. It is a field an older
build ignores and a missing one reads as false, so no version bump; the cost is
that a mirror on an older build draws an automatic compaction as an idle chat,
since the home device no longer puts it on the status line.

`RemoteTurnDriver` is the home end, read once in `main` for its effect the way
`TurnKeepAlive` is. It holds one `LocalChatHost` open per **watched** chat,
because a mirror has to see a turn happening; that is what
`SyncHub.servedChats` is for. Publishing is the
same subscription's other half, and it is deduplicated: `ChatViewState` has no
`==` and is replaced on every flush of a streaming reply, tens of times a
second, while none of what `turnState` carries changes between them. The words
themselves cross as records.

`TurnDriver` is the interface the two drivers meet on, so `TurnSurface`,
`TurnQuestions`, `Composer` and the approval banner are the same widgets at
both ends. `LocalChatHost` implements it by running the turn;
`MirrorChatDriver` implements it by sending, attachments inside the
prompt (see "Attachments" in `mirroring.md`). `chatViewProvider` is the view from whichever source a chat has, for
a page — the Context page — that only reads it.

Offline outranks everything a mirror last heard. A status line from before the
connection dropped is a turn claiming to still be alive, and an approval
nothing can carry the answer to is worse than no approval — so `_viewOf` blanks
them all.

The pairing secret's base64 handling is in `signaling/AGENTS.md`.

### One thing a loopback channel will not tell you

It shipped, and every loopback test passed it. Nothing automated will notice
the next time.

**Nothing the peer sends may be dropped before this side listens.** The other
side sends the moment *its* human has confirmed the codes, which can be long
before ours has. `SecureChannel.incoming` is single-subscription so it buffers
until the pump attaches, and the hello is read off that one subscription
rather than a second `firstWhere`. A broadcast stream here dropped whatever
landed in the gap — a microtask on loopback, a whole event-loop turn on
WebRTC. What arrives before this side has agreed is held rather than handled:
a welcome applied before the codes matched would leave mirrors behind from a
pairing that was then refused.

`SyncHub.establishForTest` is the seam: it runs the shared tail of every route
— handshake, codes-matched gate, hello, filing the peer — over a `ByteChannel`
a test supplies, so `sync_hub_pair_test.dart` stands two real hubs on a
loopback pair and proves welcome, snapshot, appends, resources, offline and
resume-from-line with no transport, offer or signaling underneath. It opens a
pairing card first, because every real route does and the codes-matched gate
has nowhere to ask otherwise.

Widget tests do not go through a hub at all: `TestApp.create(remotes:,
mirrors:, control:, drivenBy:)` overrides the four providers the pages read,
which is also what keeps every sync-unaware test working, since there is no
`SyncHub` in the container to throw. `sendForTest` is the other seam on the
hub: it sends past the mirror-side guard, which is the only way to check that
the *home* device is what refuses a peer holding nothing.
