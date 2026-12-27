# Sync settings and storage notes

See `AGENTS.md` for the sync overview.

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

The pieces are three, each a class. `mergeSettings`
(`packages/entoli_core/lib/model/sync/settings_merge.dart`) is the pure merge:
items are `profile` and `provider:<id>`, each a map of fields and each of a
`SyncedKind`, which says what else must hold of its own. The merge is three-way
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
(`SyncedSettings.renewed`): that is how a device that synced before there was a
grant to make gets them, with no server touched. The merge is
symmetric, which the tests hold: either side
reaches the same items. `SettingsSync`
(`packages/entoli_app/lib/data/sync/settings_sync.dart`, owned by the hub) is
the exchange: on connecting and on every change each side sends a
`settingsOffer` of what it has, the other merges it with its own and answers
with a `reply` holding the result, and both store that as agreed. A reply is
merged against what this device last sent rather than the agreed base, so an
edit made while the offer was out is still this device's and goes out again.
Every offer is answered, if only with the precedence, so one is never left
waiting; one is out per pair at a time, since a second would move what the
first's reply is merged against, and edits made meanwhile go with the offer the
reply prompts. A new choice of precedence is which settings to keep, as at a
first sync, so what the pair agreed under the old one is dropped.
`SettingsSyncDriver` (`packages/entoli_app/lib/app/settings_sync.dart`) is the
app's side of the `SyncedSettings` port, over one `_Kept` for each kind: it
reads the settings and the secret store into items and writes merged items back
through `saveProfileSettings`, `setProviderKey` and `setProviders`, and tells the
exchange of every change to either. A CLI provider's `command` and `env` are
this machine's, so they are not synced and a merged provider keeps the local
ones: `LlmProviderConfig.toPortableJson` and `fromPortable` say which fields
those are.

What a project or a chat sets for itself says whether it means the same on
another device (`Setting.reach`), and a test holds each to saying.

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
deletes it, and the next pair asks again: a choice the peer still holds from
before the pairing (`PairedDevice.addedAt`) is not adopted, the peer having
forgotten nothing if only this side unpaired.

## Secrets at rest

`SecretStore` is the interface; the port picks the implementation:

- **Linux**: `KeyringSecretStore` over the FreeDesktop Secret Service API
  (`freedesktop_secret`), items labelled "Entoli — sync identity" and
  "Entoli — paired devices" (and one per other kind, named by its key). The
  labels follow the app's name, so a debug build reads "Entoli (Debug)" —
  and its lookups carry a `build` attribute, so the two installs' items are
  separate, the keyring-side twin of the `entoli-debug` data directory.
  Falls back to `FileSecretStore` where no service answers (headless, minimal
  WM, the dev toolbox).
- **Android**: `FileSecretStore` under app-private storage — already out of
  every other app's reach — until Keystore wiring lands.

`encrypted` says which a build got. The provider settings read it: the
provider page's Advanced key field words its helper text by it, since "OS
keyring" and "app secret store" are different promises to make.

Sync is not the only tenant. `AppSecrets`
(`packages/entoli_core/lib/model/app_secrets.dart`) holds the provider API keys
(`provider-keys`, one JSON map under one item — one item per provider would make
a user browsing their keyring count providers) and the TURN password
(`turn-password`) in the same store. Its reads are served from a mirror filled
once at startup, because `LlmRegistry` resolves a key on the path to every model
call; the writers are the settings notifiers, which store or delete per provider
and delete the item when the map empties. `turnUsername` is *not* a secret and
stays in `settings.json` beside the TURN URL.

## Data dir layout

```
<dataDir>/sync/devices.json    # public: paired peers, addresses, last seen, unpaired ids
<dataDir>/sync/secrets.json    # private: only where no keyring answered
<dataDir>/sync/settings/<id>.json  # per peer: precedence, agreed hashes
```

Backups skip `sync/` entirely (`writeBackup` passes `skipDir` to `archiveOf`):
a backup must not carry private keys, and a restore wipes the data directory
first — so `sync/` in a backup would silently unpair this device on every
restore. The identity key itself lives in the keyring where there is one, not
in `identity.json`, which holds only public facts. See "Backing it all up" in
`packages/entoli_app/lib/ui/settings/AGENTS.md` for what else the skip keeps
out of a backup.

**`AppConfig.ensureDirs` is what creates the directory**, beside `projects/`
and the prompt directories, and neither writer here makes it. That is not a
detail either could have kept to itself: the identity is written before the
registry on a fresh install, so whichever writes first would have had to make
it for the other, and both did — until one of them didn't and the app died in
`main` before a frame on Android, where there is no keyring to
write to instead. The restore path calls `ensureDirs` for the same reason, and
it is the only one that deletes `sync/` and unpacks nothing over it.

No migration entry: the chain is additive and nothing existing moved.
