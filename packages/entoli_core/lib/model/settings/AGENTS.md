# Settings, and the store under them

See `../AGENTS.md` for the rest of the model notes.

## The store

`AppData` (`packages/entoli_core/lib/model/app_data.dart`) is what every
settings document is read and written through — this device's and the copy
kept of each paired device's. A document is addressed by its `SettingsOrigin`,
its `DataNamespace`, its project and its chat. The namespaces are
`DataNamespaces`, one per settings level (`DataNamespace.scope`): `settings`
(`settings.json`), `projectSettings` (`projects/<p>/project.json`) and
`chatMeta` (`<chat>/meta.json`). `DataNamespace.replication` says how a
namespace's data reaches another device: a document's travels as stamped keys,
and the one namespace that is not a document, `chatLog`, on its own wire, which
the chat mirror serves (`mirroring.md` in `packages/entoli_app/lib/data/sync/`).
A namespace with a wire of its own names its replicator once, through
`NamespaceReplicator.namespace` (`sync_feature.dart` beside the mirroring), and
that table is what the hub routes the namespace's arms by — only a
`DataReplication.log` namespace may be named there.
The store holds the documents only, and only they are what a peer's offer or
write may name. A namespace also declares where the replica of a paired
device's document is kept (`DataNamespace.replica`): `ReplicaStorage.disk` for
`settings` and `projectSettings`, each filed under its namespace's own folder;
`ReplicaStorage.memory` for `chatMeta`, whose files are its home device's and
are never kept here.

This device's origin reads and writes the files the app always had. A paired
device's origin, `SettingsOrigin.device(id)`, is the replica the sync layer
fills — `sync/<deviceId>/settings/settings.json` for its app settings and
`sync/<deviceId>/projectSettings/<project>.json` for a project's, so
`away: cached` answers the last value it sent across a restart — memory alone
for its chats; a write aimed at that device goes through `RemoteWriter` to its
owner.

`AppData` holds each document once, keyed by origin, namespace, project and
chat, and reloads it when the text under it changes (a notifier's save through
`AppConfig.documents`, a restore). A change and its write are one turn per
document (`_persisting`, a `KeyedQueue`), and the text is held against the
document as the write starts: a reader during a write is answered with the
same document, never a second one loaded from the text the write has already
cached, whose separate copy one of the two changes would then be lost from. A
write that fails puts the document and the held text back, so a page told the
save failed reads what was there before.

`SettingsRepo` (`settings_repo.dart`) is the typed face: `appAt`, `projectAt`
and `chatAt` give `AppSettings`, `ProjectSettings` or `ChatMeta` over a
document at an origin, and `resolve`/`own`/`write`/`putAll`/`writeAll` go
through the declarations in `keys.dart`. The whole-document read those three
views take is private: away from the device, the `away: defaulted` keys are
left out of a copy so a view reads the schema's fallback rather than what the
replica last held.

## Origins and addresses

A `SettingAddress` is `(origin, scope, project, chat)`. The chain a value
resolves through never leaves its origin: the address's own document, the
project's (the default project's for a key only projects and chats hold), the
app's `settings` document at that origin, then the declaration's fallback. A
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
  from anywhere else (`SettingsRepo.write`, `applyWrite`).
- `sync` — whether it leaves the device at all: off for Settings > Sync's own
  keys, `environment` and `providerAliases`, and held back conditionally by
  `publishWhile` (`mcpServers` and `mcpServersOff` unless `syncMcpServers`).
  A key whose gate is off is not merely withheld: its owner declares it
  withdrawn (`Setting.withdrawnIn`), and closing the gate never touches the
  owner's own value.
- `away` — what a query for an absent device answers from.
- `merge` — the `SyncedKind` (`settings_merge.dart`) the setting crosses as:
  `WholeValue` for one settled whole, or a kind merged item by item
  (`SyncedProfile`, `SyncedProviders`, `SyncedMcpServers`) whose `perItem`
  says the app carries it through its `SettingsSyncDriver`.
  `SettingKeys.mergeKinds` collects them from the schema, so a new kind is one
  declaration.
- `portable` — the wire codec where it differs from `codec`: `llmProviders`
  without this machine's `id`, `command` and `env`.
- `advancedAt` — the levels where Settings draws the row only under Advanced
  Settings.

Settings that only mean something together are `SettingKeys.groups`: a change
to any of them takes all of them.

## Away

`SettingAway` is what `resolve`, `own` and a document read answer for an origin
whose device is not connected:

- `cached` (the default) — the replica last kept here, else the fallback;
- `defaulted` — the fallback, never a stale machine-bound value (the sandbox,
  the rules, the approve mode, local models);
- `local` — this device's value at the same address. No key declares it yet:
  the policy is the schema's to carry.

## Merging

The merge is `packages/entoli_core/lib/model/sync/data_merge.dart`:
`offeredFields` (what a document offers the other side: each published key's
wire value under `v` and the stamp it last changed at), `withdrawnFields` (the
keys its owner stopped sharing, cleared at a stamp), `everyDeviceFields`
(its `everyDevice` keys alone, for a kept copy's meta), `mergeIntoReplica` (a
peer's offer into the replica kept of its document), `mergeEveryDevice` (one
shared value, the later change's) and `applyWrite` (a write sent to the owner,
refused for a `thisDevice` key or one that does not sync). Each takes the
`SettingScope` of the document it writes into: a key that only belongs to
another level is not written there, and an unknown key is kept as it came.

An offer changes a replica only where it carries a field: a key it leaves out
says nothing, so an owner that stops sharing a gated key declares it withdrawn
(`withdrawnFields`) rather than dropping it. A withdrawal is an ordinary field
with `v` null at `Setting.publishedStamp`: the later of the key's own stamp
and its gate's. The replica keeps it as a tombstone, so an offer at an older
stamp cannot bring the key back, and reopening the gate stamps the value past
it. A node key travels as its items, so its gate stamps that field instead:
no items at the gate's stamp, which the replica takes as it does any value.
No protocol change: the arm already reads a null value as cleared at its
stamp. Only the owner declares a withdrawal; a replica's reply never clears
the peer's own key.

An offer carries a value only where it has one: a group (a model and its
provider) says nothing where the offer names none of it, and where neither
side timed a change the offer fills a document that does not hold the key and
leaves one that does. A `Stamp` is `(at, by)`; a bare number in `modified` is
read as `(at, null)` — the shape written before the device rode along.
