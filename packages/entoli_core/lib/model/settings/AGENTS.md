# Settings, and the store under them

See `../AGENTS.md` for the rest of the model notes.

## The store

`AppData` (`packages/entoli_core/lib/model/app_data.dart`) is what every
settings document is read and written through, this device's and the replica
kept of each paired device's. A chat's log is not a document and not the
store's: `conv.jsonl` is the chat store's, and crosses on the chat mirror's own
wire (`mirroring.md` in `packages/entoli_app/lib/data/sync/`). What else a pair
shares (a chat kept offline, its resources, the secret store) is its own
feature's too.

A document is addressed by its `SettingAddress`. The namespaces are the
`DataNamespace` enum, one per level (`DataNamespace.of(scope)`): `settings`
(`settings.json`), `projectSettings` (`projects/<p>/project.json`) and
`chatMeta` (`<chat>/meta.json`), and only these may a peer's offer or write
name (`DataNamespace.named`). `AppData.holds` is whether an address is one the
store can hold: each name one a file may be filed under, and the level the
address says.

A paired device's origin, `SettingsOrigin.device(id)`, is the replica the sync
layer fills, filed under `sync/<id>/<namespace>/` except a chat's, held in
memory alone. So `away: cached` answers the last value it sent across a
restart, and a write aimed at that device goes through `RemoteWriter` to its
owner. A replica's document stamps no `by`: a change merged into it keeps the
stamps it came with. `forget(deviceId)` drops what was held of the device and
removes `sync/<deviceId>` whole; `remove` drops one document and its file, as
deleting a chat does.

`AppData` holds each document once, keyed by its address, and reloads it when
the text under it changes (a notifier's save through `AppConfig.documents`, a
restore). Every change, a merge's and a paired device's write included, goes
through `AppData.update(at, change:)`: the change and its write are one turn
per document (`_persisting`, a `KeyedQueue`; `settle` waits for them all). The
new text is held against the document before anything is awaited, so a reader
during the write gets that same document; a second one loaded from the text
would lose one of the two changes. A write that fails puts the document and the
held text back, so a page told the save failed reads what was there before;
`SettingsDocument.restore` keeps whether a document is a copy, so rolling back
the store's own does not make it a draft. `forget` waits for writes in flight,
so none puts a file back into the replica folder it deletes.

`ChatRepository` adds a turn per chat and per project (`_documentTurns`, via
`_atChat` and `_atProject`) that a settings write shares with that chat's or
project's move and delete, so a write checked against a directory cannot land
after the directory went. A paired device's write lands through
`inDocumentTurn(at, write)`.

`SettingsRepo` (`settings_repo.dart`) is the typed face: `appAt`, `projectAt`
and `chatAt` give `AppSettings`, `ProjectSettings` or `ChatMeta` over a
document at an origin, and `resolve`/`own`/`putAll`/`writeAll` go
through the declarations in `keys.dart`. The whole-document read those three
views take is private: away from the device, the `away: defaulted` keys are
left out of a copy so a view reads the schema's fallback rather than what the
replica last held.

## Origins and addresses

A `SettingAddress` is `(origin, scope, project, chat)`; a project named
`default` is null, the default project, since a peer may send that name for
it. The chain a value resolves through never leaves its origin: the address's
own document, the project's (the default project's for a key only projects
and chats hold), the app's `settings` document at that origin, then the
declaration's fallback. `SettingsRepo` answers it once (`resolve`, and `above`
and `inherited` for the levels past the address's own); the app's scope
classes ask it rather than keeping a chain of their own. A
paired device's replica answers as that device's own document does, so a chat
on another device reads that device's chat, project and app documents — never
this one's. Only a setting's `away` policy crosses over, and only while the
other device is not connected.

## The declaration

Everything the store, the pages and the sync layer know about a key is on its
`Setting` in `keys.dart`:

- `scopes` — the levels that may hold it: the app's, a project's, a chat's.
- `reach` — `everyDevice` is one shared value (the later change wins, a tie
  the pair's precedence) and a paired device may write it; `thisDevice` is
  each device's own slot, published and readable at its origin and refused
  from anywhere else (`SettingsRepo._remoteRefusal`, and the owner's check of
  a write in `SettingsSync`).
- `sync` — whether it leaves the device at all: off for Settings > Sync's own
  keys, `environment` and `providerAliases`, and held back conditionally by
  `publishWhile` (`mcpServers` and `mcpServersOff` unless `syncMcpServers`).
  A key whose gate is off is not merely withheld: its owner declares it
  withdrawn (`withdrawnFields`), and closing the gate never touches the
  owner's own value.
- `away` — what a query for an absent device answers from.
- `merge` — null for a value settled whole, the later change's; else the
  `SyncedKind` (`settings_merge.dart`) whose items are merged one at a time
  (`SyncedProfile`, `SyncedProviders`, `SyncedMcpServers`), which the app
  carries through its `SettingsSyncDriver`. A new kind goes in
  `SyncedKind.all`.
- `advancedAt` — the levels where Settings draws the row only under Advanced
  Settings.

Settings that only mean something together are `SettingKeys.groups`: a change
to any of them takes all of them.

## Away

`SettingAway` is what `resolve`, `own` and a document read answer for an origin
whose device is not connected:

- `cached` (the default) — the replica last kept here, else the fallback;
- `defaulted` — the fallback, never a stale machine-bound value (the sandbox,
  the rules, the approve mode, local models).

## Merging

The merge is `packages/entoli_core/lib/model/sync/data_merge.dart`:
`offeredFields` (what a document offers the other side: each published key's
wire value under `v` and the stamp it last changed at), `withdrawnFields` (the
keys its owner stopped sharing, cleared at a stamp), `everyDeviceFields`
(its `everyDevice` keys alone, for a kept copy's meta), `mergeIntoReplica` (a
peer's offer into the replica kept of its document) and `mergeEveryDevice` (one
shared value, the later change's). Each takes the
`SettingScope` of the document it writes into: a key that only belongs to
another level is not written there, and an unknown key is kept as it came.

An offer changes a replica only where it carries a field: a key it leaves out
says nothing, so an owner that stops sharing a gated key declares it withdrawn
(`withdrawnFields`) rather than dropping it. A withdrawal is an ordinary field
with `v` null at `Setting.publishedStamp`: the later of the key's own stamp
and its gate's. The replica keeps it as a tombstone, so an offer at an older
stamp cannot bring the key back, and reopening the gate stamps the value past
it. A key merged item by item travels as its items, so its gate stamps that
field instead: no items at the gate's stamp, which the replica takes as it
does any value. Only the owner declares a withdrawal; a replica's reply never
clears the peer's own key.

An offer carries a value only where it has one: a group (a model and its
provider) says nothing where the offer names none of it, and where neither
side timed a change the offer fills a document that does not hold the key and
leaves one that does. A `Stamp` is `(at, by)`; a bare number in `modified` is
read as `(at, null)` — the shape written before the device rode along.
