# Sync settings notes

See `AGENTS.md` for the sync overview, and `storage.md` for the secret store
and what sits under `<dataDir>/sync/`.

## Keeping the profile and providers in step

A pair keeps the user's profile and their providers the same on both devices,
each provider's key with it. It is opt in per pair, and the choice is who wins
a conflict: this device, the peer, or neither, which is the two not syncing
these at all. The first time two devices meet with nothing chosen, both ask
(`SettingsSyncPrompt` over the shell, the same three segments as the paired
device's page, `SettingsSyncChoice`); a choice made on either is sent with the
time it was made, and the later of the two devices' choices is both's
(`SyncPrecedence.later`, ties broken by winner so both settle the same way).
Nothing but the question travels until one has been made.

The pieces are four, each a class. `mergeSettings`
(`packages/entoli_core/lib/model/settings/settings_merge.dart`) is the pure
merge: items are a map of fields each, of a `SyncedKind` — `WholeValue` for a
setting settled whole (the profile), `SyncedProviders` (`provider:<id>`) and
`SyncedMcpServers` (`mcp:<id>`) — which a declaration names by its
`Setting.merge` and which says what else must hold of its own; the kinds are
collected from the schema (`SettingKeys.mergeKinds`). The merge is three-way
against what the two last agreed. A field only one side changed since keeps that
edit, so the latest edit wins wherever there is no conflict; one both changed
differently is the winner's; an item one side removed and the other left alone
goes, and one removed against an edit is the winner's to keep or drop. With
nothing agreed, a first sync, an item one side has is kept and one both have and
that differs is taken whole from the winner: the profile the user chose to keep,
not a mix. A provider's hand-added models are the exception: `SyncedProviders`
splits them into a field each (`customModels:<id>`) for the merge and its base,
and one only one device has is kept even at a first sync. The app's remote
MCP servers are a kind too (`mcp:<id>`, with their headers), and the one kind
a device can leave out: each that syncs them holds an `mcp` item, and where
either lacks it the kind's items stay out of the merge on both sides
(`SyncedKind.sharedBy`), so switching it off on one device is not read as
removing every server from the other. A server that arrives switched on is
granted to the agents that list their tools, as adding one in Settings is, and
a renamed one carries its grant across; one switched off syncs as off and is
not granted. Switching MCP sync off and on while the two are connected grants
the servers it syncs on that device, and the peer, which saw the kind left out
and so has lost it from its base, is sent it as shared anew
(`SyncedNodes.renewed`): that is how a device that synced before there was a
grant to make gets them, with no server touched. The merge is
symmetric, which the tests hold: either side
reaches the same items. `NodeFields` (`node_fields.dart` beside
`settings_sync.dart`) is the item-merged half: it reads and writes those
settings through the codec bound to it (`SyncedNodes`), so `SettingsSync`
(`packages/entoli_app/lib/data/sync/settings_sync.dart`, owned by the hub) is
the exchange: on connecting and on every change each side sends a `dataOffer`
of what it has, the other merges it with its own and answers with a `reply`
holding the result, and both store that as agreed. A reply is
merged against what this device last sent rather than the agreed base, so an
edit made while the offer was out is still this device's and goes out again.
Every offer is answered, if only with the precedence, so one is never left
waiting; one is out per pair at a time, since a second would move what the
first's reply is merged against, and edits made meanwhile go with the offer the
reply prompts. A new choice of precedence is which settings to keep, as at a
first sync, so what the pair agreed under the old one is dropped. That choice
is about the app's own document only: a project's and a chat's settings are
their home device's, and travel from the pairing on whichever way the pair
chose to settle conflicts.
`SettingsSyncDriver` (`packages/entoli_app/lib/app/settings_sync.dart`) is the
app's side of the `SyncedNodes` port: it reads each setting the schema merges
item by item (`SettingKeys.itemMerged`, which it must carry — a test holds
that) — the profile (`_ProfileNode`, one item whose fields merge one by one),
the providers (`_ProviderNode`, each with its key from `appSecretsProvider`)
and the remote MCP servers (`_McpNode`, each with its headers and its grant) —
and writes merged items back (the profile, the providers' setting and the
secret store's keys, the MCP servers' list), telling the exchange of every
change to either. A CLI provider's `command` and `env` are
this machine's, so they are not synced and a merged provider keeps the local
ones: `LlmProviderConfig.toPortableJson` and `fromPortable` say which fields
those are.

What a project or a chat sets for itself says whether it means the same on
another device (`Setting.reach`), and a test holds each to saying.

## The settings documents

Every settings file is a document of one store, `AppData` with `SettingsRepo`
as its typed face: its namespaces, the declaration each key has in `keys.dart`
(`reach`, `sync`, `away`) and what the merge functions do are in
`packages/entoli_core/lib/model/settings/AGENTS.md`. What follows is how one
crosses the wire.

A document crosses as a `dataOffer` of its fields — each key its wire value
under `v` and the stamp it last changed at, `at` and the device `by` — and a
project's or a chat's is offered when followed and on every change. A key its
publication gate withholds goes as a withdrawal, not an omission: `v` null at
the gate's stamp, kept as a tombstone, a node key stamped by the gate so a
reopened one beats it (`withdrawnFields`). A replica's reply declares none. The
receiver merges the offer into the copy it keeps of the sender's document, filed
under `sync/<deviceId>/<namespace>/` (`settings/settings.json` for its app
settings, `projectSettings/<project>.json` for a project's) so an absent device
answers its last one across a restart; a chat's replica is in memory alone
(`DocumentNode.retention`), as a mirrored chat always was — its files are the
device's own. A peer names the file its offer is filed under, so an offer naming
a namespace that is not a settings document (`DataNamespace.named`) or an
address `AppData.holds` refuses — a level that does not match, or an unknown
name — is dropped unread. An item-merged setting arrives as its items: an app
replica keeps those the owner shares in the shape its own document keeps them
(`SyncedNodes.replicaFields`), so the paired device's page reads its providers;
MCP servers are that device's own and are not kept. A change written from
elsewhere is a `dataWrite`, answered by the owner: it lands on the owner's own
document with the writer's clock as the stamp and the writer as `by`, the owner
reports the document (chat meta or project settings) and re-anchors its chats
where the key was `tempChatTtl`, and it offers the document back to the writer
and to whoever follows it before it replies `ok`; a key the owner will not have
changed — its own `thisDevice` one, one it does not sync — comes back refused
with the reason. `mergeIntoReplica`, `mergeEveryDevice` and `applyWrite`
(`model/sync/data_merge.dart`) are the whole of the merge; nothing in a
namespace's name picks any of it.

A merge landing here is the pair's, so it does not offer itself back; a change
made while one lands goes out once it has. A settings page saving a paired
device's document (`SettingsRepo.writeAll` at a remote origin) sends only the
keys its draft changed: one that moved on the owner meanwhile keeps the owner's,
and one the draft never held is not the draft's to clear.

`dataOffer` and `dataWrite` are protocol 18's: the `settingsOffer` arm and the
settings fields of the project and chat arms are gone, so an older build
closes the link on an arm it cannot parse. A new setting is one declaration
in `keys.dart` and never bumps the version; only the envelope or an arm
changing does (`mirroring.md`).

A provider is synced by its id, so a rename on one device is the same
provider renamed on the other, the winner's name where both renamed it. Names
stay unique (`providerNameKey`: case and surrounding space aside), being what
the user tells two apart by: two entries the merge leaves sharing one — each
device having added Ollama Cloud for itself, under an id of its own — are one
too many. The one the winner has under that name stays, and the other goes
with its key and a program's sign-in; where the winner has neither under it,
the first by id. A chat or a model role names its provider by id, so on the
device whose entry went the driver hands `setProviders` what replaced it:
the roles move to the kept one, and the chats follow `providerAliases`, this
machine's map of a replaced id to its replacement, which `chatModelOf` reads
through. The exchange reaches peers by id, through the hub's
send, and the hub tells it which are connected.

What a pair agreed is kept per peer in `sync/settings/<peer-id>.json`
(`FileSettingsLedger`), with the precedence; `SettingsSync` is its only
writer, so it reads each once and keeps it, and the offer awaiting a reply
lives in memory, meaning nothing past the connection. It holds a
hash of each field, not the field, so the keys are not on disk outside the
secret store; a hash is enough to tell which side changed a field. Unpairing
deletes it with the replica under `sync/<deviceId>/` and forgets what was held
of that device, and the next pair asks again: a choice the peer still holds
from before the pairing (`PairedDevice.addedAt`) is not adopted, the peer
having forgotten nothing if only this side unpaired.
