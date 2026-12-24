# Sync lifecycle and hub wiring

See `AGENTS.md` for the sync overview.

## Keeping a connection through the screen going dark

On Android the process freezes when the screen does, and a frozen process's
data channel is a channel the peer has already lost — this is why the phone's
end of a pair goes quiet overnight while the desktop still lists it. The
answer is the foreground service of "Staying alive off screen" in
`android/AGENTS.md`, as the sync `BackgroundJob`.

`SyncKeepAlive` (`sync_keep_alive.dart`) is the keep-alive's owner, the same
shape `TurnKeepAlive` is for turns: it watches `hub.peers`, reports the
connected peers to `BackgroundWork.syncing`, and answers the notification's
Disconnect by calling the same `hub.disconnect` the Sync page's row does —
which is what drops the statuses, empties the list, and releases the service.
What "connected" means is `PeerStatus.isEngaged`'s, beside the statuses it
names: a dial counts, and a status added later is decided once beside the
enum rather than again in the keep-alive. The hold is the setting's:
`syncKeepAlive` in `settings.json`, off by default (a wake lock and a
notification for as long as a device is connected is a cost nobody opted
into), read live through a closure the way the hub reads its own settings,
and reached by the switch itself through a `ref.listen` on the provider —
so turning it off mid-connection releases at once, not at the next status
change. A peers change that answers what the last one answered does not
cross the channel at all: a failing dial elsewhere and a registry seed are
free.

What it does not buy: a peer dialling *in* while nothing holds the process.
Android refuses to start a foreground service from the background, so an
inbound dial against a frozen process still fails honestly — the setting
covers keeping a connection, not answering one with the app dead. And Android
15's six-hour-a-day `dataSync` cap ends the hold the way it ends a turn's:
`onTimeout` drops the service and leaves the connection merely killable.

## The container's half of the hub

The hub is built in `main` before the container, so the repository the whole
serving side is built on — the chat list in a welcome, the change feed behind
every append, the records a `chatOpen` is answered with — has to be handed to
it afterwards. `attach` is called in `main`, **before `ensureReady`**: that is
what starts listening, and a peer landing during it would otherwise run the
whole handshake against a hub with no repository and be sent no welcome.

It shipped called from nowhere. Every test called it in its own harness, so a
real device paired, went green, and served nothing at all. `main` is not
reachable from a test, so what is pinned instead is the symptom —
`SyncHub.isServing`, false for a hub that will serve nothing.

The Sync page's device list is `peers` and not the registry, for the same
kind of reason: the registry read the page was holding was made when the page
was built, so a device paired while it was open did not appear until the page
was left and come back to. `ensureReady` seeds `peers` from the registry
before anything else, so the already-paired are there from the first frame.
