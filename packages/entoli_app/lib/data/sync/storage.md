# Sync storage notes

See `AGENTS.md` for the sync overview, and `settings.md` for what crosses as a
settings document.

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
<dataDir>/sync/<deviceId>/<namespace>/  # that device's documents, as it last sent them
<dataDir>/sync/offline/<deviceId>/projects/<project>/  # chats kept for when it is away
```

A paired device's documents are filed under its own directory, one folder per
namespace: `settings/settings.json` for its app settings and
`projectSettings/<project>.json` for a project's, so an absent device answers
its last-known settings across a restart. A chat's settings are not filed: that
replica is held in memory while this device runs, a mirrored chat's files being
its home device's own. A replica is written only through `AppData.update`, as
every document is, an offer merged in that document's turn; unpairing's
`AppData.forget` waits for writes in flight before it deletes the folder.

Backups skip `sync/` entirely (`writeBackup` passes `skipDir` to `archiveOf`):
a backup must not carry private keys, and a restore wipes the data directory
first — so `sync/` in a backup would silently unpair this device on every
restore. The identity key itself lives in the keyring where there is one, not
in `identity.json`, which holds only public facts. See "Backing it all up" in
`packages/entoli_app/lib/ui/settings/AGENTS.md` for what else the skip keeps
out of a backup.

**`AppConfig.ensureDirs` is what creates the directory**, beside `projects/`
and the prompt directories, and neither the identity nor the registry makes it
(the replicas and the pair ledger, `settings_ledger.dart`, make their own
folders under it). That is not a
detail either could have kept to itself: the identity is written before the
registry on a fresh install, so whichever writes first would have had to make
it for the other, and both did — until one of them didn't and the app died in
`main` before a frame on Android, where there is no keyring to
write to instead. The restore path calls `ensureDirs` for the same reason, and
it is the only one that deletes `sync/` and unpacks nothing over it.

No migration entry: the chain is additive and nothing existing moved.
