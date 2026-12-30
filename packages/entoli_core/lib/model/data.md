# The data store and its nodes

Where a namespace's bytes come from and go to. The store's settings half is
`settings/AGENTS.md`; the sync layer over it, `packages/entoli_app/lib/data/sync/`.

## The store

`AppData` (`packages/entoli_core/lib/model/app_data.dart`) is what every
settings document and chat log is read and written through. It keeps what no
namespace owns:

- **the address space** — `SettingAddress` (origin, level, project, chat), and
  the replica kept of each paired device; `connect`/`disconnect` say whether a
  device is reachable, which is what the `away` policies answer from.
- **lifetime** — a document is held once, keyed by its address, and reloaded
  when the text under it changes (a notifier's save through
  `AppConfig.documents`, a restore). A log is not held: it is read and written
  as its file holds it.
- **order** — one turn at a time per address (`_persisting`, a `KeyedQueue`),
  and `settle` waits for them all. A document's turn writes, then tells the
  address's listeners; a log's turn only writes.
- **`forget(deviceId)`** — drops what was held of the device, has each node
  drop its own, and removes `sync/<deviceId>` whole. A kept copy's log is not
  under it: it is in that device's offline project, which `offline_copies`
  drops.

A write made through `AppConfig.documents` is not the store's; it is picked up
by the next read because the document is held against the text it was read
from.

## A node

`DataNode<V>` (`data_node.dart`) is one namespace's data as the store keeps it.
`namespace` says which; the rest is the node's to answer:

- `retention(at)` — whether that address's data is `owned` here (this device's
  own files), `kept` (a copy of another device's) or `memory` (nothing on
  disk).
- `path(config, at)` — the file it is filed in; nothing asks where a `memory`
  one is.
- `decode(host, text, at)` / `encode(value, at)` — the format.
- `write(host, at, text)` — how the bytes land, making what they are filed in,
  with nothing awaited before the text is its file's: the store has held the
  document's text already.
- `forget(host, deviceId)` — what unpairing drops; nothing by default.

`DataHost` is what a node is handed to find and write its files: the
`AppConfig` that names them, and this device's id, which a document stamps its
changes with.

The store asks nothing else of a node, so no part of it switches on the
namespace: a new namespace is a new `DataNode` and its place in
`DataNamespace`, not a branch in the store. What a node does not do is watch:
listeners are the store's, told when a write landed, and a mirror's records
arriving are the chat mirror's own event (`data/sync/mirroring.md`).

## `DocumentNode`

`DocumentNode` (`settings/document_node.dart`) holds the three document
namespaces, one per settings level: `settings` (`settings.json`),
`projectSettings` (`projects/<p>/project.json`) and `chatMeta`
(`<chat>/meta.json`). Each is a keyed JSON document whose `modified` map stamps
each key, and a replica of another device's is filed under the namespace's own
folder — `sync/<deviceId>/settings/settings.json`,
`sync/<deviceId>/projectSettings/<project>.json` — except a chat's replica,
which is held in memory alone. A document read from a replica carries no `by`,
so a change merged into it keeps the stamps it came with. Its `write` makes the
directory before `documents.write` caches the text, in one turn of the event
loop, so no reader finds the held text and the file apart. `forget` drops
`sync/<deviceId>/<namespace>/` and logs what it could not. `remove` drops one
document and its file, as deleting a chat does.

## `ChatLogNode`

`ChatLogNode` (`chat_log_node.dart`) holds `chatLog`, `conv.jsonl`: one
`ChatRecord` to a line, appended as a turn happens (`append`), never rewritten
but by `replace` for a kept copy made what its home device says it is. An
`append` of nothing writes nothing and makes no file, and `append` does not
make the chat's directory — the state write that made the chat did — where
`write` does. Its
address comes from the chat and its project — `ChatLogNode.address` — where an
`OfflineProject` name is the copy kept of the device whose project it is in; a
chat of a paired device with no copy kept here has no log of ours, and
`retention` refuses it. Its path is the chat's own `conv.jsonl`
(`AppConfig.convFile`), there and in the kept copy alike. `hash` and `begins`
name a log and a prefix of it, which is how two devices agree where one
continues the other's.

## What owns what

- A node owns where its file is, its format, its retention and its cleanup on
  unpairing. A new storage layout is a node's change alone.
- The store owns the address, the cache, the ordering and the telling.
- The data directory's layout itself is `config.dart`; who lists the copies
  kept of another device's chats is `offline_copies.dart` in the app.
- What a peer's settings offer or write may name is the documents'
  (`DataNamespace.documents`, `named`); the log crosses on the chat mirror's
  own wire and no settings arm carries it.
