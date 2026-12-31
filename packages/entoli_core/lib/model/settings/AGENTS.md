# Settings, and the store under them

See `../AGENTS.md` for the rest of the model notes.

## The store

`AppData` (`packages/entoli_core/lib/model/app_data.dart`) is what every
settings document is read and written through, this device's and the replica
kept of each paired device's. Nothing else is in it: a chat's log,
`conv.jsonl`, is the chat store's and crosses on the chat mirror's own wire
(`mirroring.md` in `packages/entoli_app/lib/data/sync/`), and what else a pair
shares (a chat kept offline, its resources, the secret store) is its own
feature's.

A document is addressed by its `SettingAddress`, its kind a `DataNamespace`,
one per level: `settings` (`settings.json`), `projectSettings`
(`projects/<p>/project.json`) and `chatMeta` (`<chat>/meta.json`).

A paired device's origin, `SettingsOrigin.device(id)`, is the replica the sync
layer fills (where it is filed: "Data dir layout" in
`packages/entoli_app/lib/data/sync/storage.md`). So `away: cached` answers the
last value it sent across a restart, and a write aimed at that device goes
through `RemoteWriter` to its owner. A replica's document stamps no `by`: a
change merged into it keeps the stamps it came with. `forget(deviceId)` drops
what was held of the device and removes `sync/<deviceId>` whole; `remove` drops
one document and its file, as deleting a chat does. Both wait for writes in
flight first.

`AppData` keeps one copy of each document and reloads it when its file changes
underneath (a restore, a notifier's save). Every change, a merge's and a peer's
write included, goes through `AppData.update(at, change:)`, which changes the
document and writes its file as one turn per document. The new text is
recorded before the write starts, so a reader meanwhile gets the changed copy
rather than reloading the old text and losing one of two changes. A write that
fails puts the document back, so a page told its save failed shows what was
there before.

`ChatRepository` adds a turn per chat and per project (`_documentTurns`) that a
settings write shares with that chat's or project's move and delete, so a write
checked against a directory cannot land after the directory went.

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
declaration's fallback. `SettingsRepo` answers it (`resolve`, `above`,
`inherited`) for the app's scopes and a turn alike. A paired device's replica
answers as that device's own document does, so a chat
on another device reads that device's chat, project and app documents — never
this one's. Only a setting's `away` policy crosses over, and only while the
other device is not connected.

## The declaration

Everything the store, the pages and the sync layer know about a key is on its
`Setting` in `keys.dart`:

- `scopes` — the levels that may hold it: the app's, a project's, a chat's.
- `reach` — `everyDevice` (the default) is one shared value (the later change wins, a tie
  the pair's precedence) and a paired device may write it; `thisDevice` is
  each device's own slot, published and readable at its origin and refused
  from anywhere else (`SettingsRepo._remoteRefusal`, and the owner's check of
  a write in `SettingsSync`).
- `sync` — whether it leaves the device at all: off for Settings > Sync's own
  keys, `environment` and `providerAliases`, and held back conditionally by
  `publishWhile` (`mcpServers` and `mcpServersOff` unless `syncMcpServers`),
  whose closing withdraws the key (see "Merging") and never touches the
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

The merge is `packages/entoli_core/lib/model/sync/data_merge.dart`, whose doc
comments say what each function does. Each takes the `SettingScope` of the
document it writes into: a key that only belongs to another level is not
written there, and an unknown key is kept as it came.

A key an offer leaves out says nothing, so an owner that stops sharing a gated
key declares it withdrawn: `v` null at `Setting.publishedStamp`, the later of
the key's stamp and its gate's, kept by the replica as a tombstone. A key
merged item by item is withdrawn as no items at the gate's stamp. Only the
owner declares a withdrawal; a replica's reply never clears the peer's own key.

A `Stamp` is `(at, by)`; a bare number in `modified` is read as `(at, null)`,
the shape written before the device rode along.
