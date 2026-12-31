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

The pieces are four. `mergeSettings`
(`packages/entoli_core/lib/model/settings/settings_merge.dart`) is the pure
merge: items are a map of fields each, of a `SyncedKind` (a key's
`Setting.merge`) — `SyncedProfile` (the profile, field by field),
`SyncedProviders` (`provider:<id>`) and `SyncedMcpServers` (`mcp:<id>`, with
their headers). The merge is three-way against what the two last agreed. A
field only one side changed since keeps that edit, so the latest edit wins
wherever there is no conflict; one both changed
differently is the winner's; an item one side removed and the other left alone
goes, and one removed against an edit is the winner's to keep or drop. With
nothing agreed, a first sync, an item one side has is kept and one both have and
that differs is taken whole from the winner: the profile the user chose to keep,
not a mix. A provider's hand-added models are the exception: `SyncedProviders`
splits them into a field each (`customModels:<id>`) for the merge and its base,
and one only one device has is kept even at a first sync. The MCP servers are
the one kind a device can leave out: each that syncs them holds an `mcp`
item, and where either lacks it the kind's items stay out of the merge on both
sides
(`SyncedKind.sharedBy`), so switching it off on one device is not read as
removing every server from the other. A server that arrives switched on is
granted to the agents that list their tools, as adding one in Settings is, and
a renamed one carries its grant across; one switched off syncs as off and is
not granted. Switching MCP sync off and on while the two are connected grants
the servers it syncs on that device, and the peer, which saw the kind left out
and so has lost it from its base, is sent it as shared anew
(`SyncedNode.renewed`): that is how a device that synced before there was a
grant to make gets them, with no server touched. The merge is
symmetric, which the tests hold: either side
reaches the same items. `NodeFields` (`node_fields.dart` beside
`settings_sync.dart`) is the item-merged half: it reads and writes those
settings through the `SyncedNode` bound for each, so `SettingsSync`
(`packages/entoli_app/lib/data/sync/settings_sync.dart`, owned by the hub) is
the exchange: on connecting and on every change each side sends a `dataOffer`
of what it has, the other merges it with its own and answers with a `reply`
holding the result, and both store that as agreed. A reply is
merged against what this device last sent rather than the agreed base, so an
edit made while the offer was out is still this device's and goes out again.
Every offer is answered, if only with the precedence, so one is never left
waiting; one is out per pair at a time, and edits made meanwhile go with the
offer the reply prompts; a reply to an offer a reconnect superseded is
dropped. A new choice of precedence is which settings to keep, as at a first
sync, so what the pair agreed under the old one is dropped. That choice is
about the app's own document only: a project's and a chat's settings are their
home device's, and travel from the pairing on whichever way the pair chose to
settle conflicts.
`SettingsSyncDriver` (`packages/entoli_app/lib/app/settings_sync.dart`) binds
one `SyncedNode` per key in `SettingKeys.itemMerged` (a test holds it to all of
them): `_ProfileNode`, `_ProviderNode` (each with its key from
`appSecretsProvider`) and `_McpNode` (each with its headers and its grant),
each writing merged items back. Nobody tells the exchange of a change: it
watches this device's app document in `AppData`. A CLI provider's `command`
and `env` are this machine's, so they are not synced and a merged provider
keeps the local ones: `LlmProviderConfig.toPortableJson` and `fromPortable`
say which fields those are.

What a project or a chat sets for itself says whether it means the same on
another device (`Setting.reach`, every device unless it says otherwise), and a
test holds every key that never leaves the device to `thisDevice`.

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
(`FileSettingsLedger`, `settings_ledger.dart`), with the precedence; `SettingsSync` is its only
writer, so it reads each once and keeps it, and the offer awaiting a reply
lives in memory, meaning nothing past the connection. It holds a
hash of each field, not the field, so the keys are not on disk outside the
secret store; a hash is enough to tell which side changed a field. Unpairing
deletes it, as `AppData.forget` does the replica, and the next pair asks
again: a choice the peer still holds
from before the pairing (`PairedDevice.addedAt`) is not adopted, the peer
having forgotten nothing if only this side unpaired.

## The settings documents

Every settings file is a document of `AppData`; the store, each key's
declaration and the merge are in
`packages/entoli_core/lib/model/settings/AGENTS.md`. This is how a document
crosses the wire.

A document crosses as a `dataOffer` of its fields (`offeredFields`, with
`withdrawnFields` for what a gate holds back), a project's or a chat's when
followed and on every change, and the receiver merges it into the replica it
keeps of the sender's document (filed as `storage.md` says). The offer names
the file it goes in, so one naming a namespace that is not a settings document
(`DataNamespace.named`) or an address `AppData.holds` refuses is dropped
unread. An item-merged setting arrives as its items: an app replica keeps those
the owner shares in its own document's shape (`SyncedNode.replicaFields`), so
the paired device's page reads its providers; MCP servers are that device's own
and are not kept. The merge follows each key's declaration, never the
namespace's name.

A change written from elsewhere is a `dataWrite`, answered by the owner
(`SettingsSync._applyWrite`): it lands through `AppData.update`, a chat's or a
project's in its document turn (`ChatRepository.inDocumentTurn`) so a move or
delete cannot cross it, stamped at the owner's clock with the writer as `by`.
The owner then reports the document, re-anchors TTLs where `tempChatTtl` moved
and offers the document back to the writer (`SyncHub._documentWritten`) before
it replies `ok`. It refuses, with the reason, an app-scope write where the pair
does not sync app settings, and `writeCheck` a key this build does not know, an
item-merged one (`llmProviders`, `profile`), a `thisDevice` one, and one moved
since the writer read it. Every write gets a reply, a refusal where saving
failed.

What a merge changes here is held back from offers until it has landed, then
offered once, so no peer is sent a document half merged. A settings page
saving a paired device's document (`SettingsRepo.writeAll` at a remote origin)
sends only the keys its draft changed: one that moved on the owner meanwhile
keeps the owner's, and one the draft never held is not the draft's to clear.

A new setting is one declaration in `keys.dart` and never bumps the protocol,
since a build keeps a key it does not know as it came; what does bump it, and
the version these arms need, is "Writing to a mirrored chat" in
`mirroring-writes.md`.
