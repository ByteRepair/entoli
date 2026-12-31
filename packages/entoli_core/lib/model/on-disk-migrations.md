# Migrations

See `AGENTS.md` for the section index.

## Migrations

**A release that moves anything under `<dataDir>` carries a migration, in the
same PR as the move.** Its entry goes in `migrations.dart`: `migrations` is a
chain, oldest first, each entry written against the layout the one above
leaves and nothing older, so a directory several releases behind runs the
entries after it in order (0.1.2 to 0.1.3 to 0.2.0 to 1.0.0) and no entry
knows every earlier shape. Name it by the version being released —
`pubspec.yaml`'s and nothing else; see "Releasing".

`<dataDir>/version` holds the release whose entry last ran — not the app's
version: a release that leaves the layout alone leaves the stamp where it was,
so it always names an entry. A data directory this launch created is stamped
at the end of the chain and runs nothing; one with no stamp is older than every
entry and runs all of them; a stamp naming no entry this build has was written
by a newer build and is left as is. `AppConfig.load` runs the chain, and so
does `restoreBackup`, a backup unpacking the layout (and stamp) of the build
that made it.

**A change to the data directory is an entry in the chain**, never a function
launch calls beside it: only the stamp records it has run. What an entry lacks
is passed to every entry, as `deleteTree` is. Beside the chain are only
`relocateDataDir` (before there is a directory to stamp; iOS's move from
Documents into the App Group) and `deleteLeftovers` (what nothing reads and no
launch waits on).

**Migration code lives in `migrations.dart` alone.** A reader knows today's
shape and a later build's (an unknown name falls back), never an earlier
one's: an entry rewrites an older file.

Three rules. **A shipped entry is never edited**: an installed copy has run it
and will not again, so a change reaches only directories that were behind.
**An entry spells its paths out** — it gets a filesystem, the data directory
and a `deleteTree` that gets past read-only directories, not an `AppConfig`,
whose `workspaceDir` answers for this build's layout, not the one being
moved. **An entry does nothing where what it moves is absent**, since it also
runs over restored backups and directories where the user deleted the path.
Two layout changes since 1.0.0 have no entry: `commands/` became `skills/` (a
private app with no released directory, so a leftover `commands/` is simply
not read) and `memory/` (created on first use, never moved).

The first entry, 8.0.0's, names the main agent: every `conv.jsonl` reply with
no author became `@athena`'s, every say addressed to nobody addressed to her
(see "The room and its participants" in
`packages/entoli_core/lib/model/room/AGENTS.md`), and each message's
`documents` map became `references`, keys in order (see "Skills and agents" in
`skills-and-agents.md`). Meaning changes are migrations as much as moves. Then: 8.4.0's
gathers what readers had been holding — settings under old names
(`opencodeEnv`, `approveCommands`, `localModelKvCacheChats`,
`useProjectMemory`), provider entries from 7.0.0 or
older, and triggers in the reminder shape; a command rule's old `writes` key
is dropped, not carried. 8.9.0's marks every paired device's name the user's
(`renamed`), since a record from before could not say, except a phone's bare
"localhost". 8.10.0's drops the palette keys (`primaryColour`,
`secondaryColour`, `cornerRadius`, `systemPalette`) from `settings.json`, the
palette being fixed. `arm64-linux` (iOS alone, whose Linux became arm64)
deletes every CLI provider, moves the roles they held to a remaining provider
and turns `providerSet` off, so the next launch asks for a provider (see "How
Settings is built" in `packages/entoli_app/lib/ui/settings/AGENTS.md`); x86
Alpine, the CLI programs and Byte Repair's cache tools are
`deleteLeftovers`', which no launch waits on. 9.10.0's gives an install with a
title model the same model for suggested replies (unset is Off).
`model-by-model-sync` drops the one hash a pair agreed for all of a provider's
hand-added models, which sync one at a time. `voice-on-device` names the
on-device provider on a voice model saved without one, and turns
hold-to-talk into voice mode opening muted. `automatic-models` writes Off
where a model setting held nothing (nothing being Automatic now).
`memory-without-index` deletes the search index each project kept beside its
memories. `byte-repair-skills` makes the built-in Byte Repair project ordinary
with its chats and workspace, or removes it where it had none. The last,
`tinyasr-model`, turns a saved TinyASR pack pick into the one TinyASR model:
the language a one-language pack pinned becomes `voiceLanguage`, and an unset
one on a multi-language pack stays unset so Detect applies. Removing an old name
from a reader is safe against sync only because every build on the current
`SyncIdentity.protocolVersion` already writes today's name: a peer sends
`toJson`, never a file, so the day one does not, the protocol is bumped with
the reader. A `plan` record is such a change: a build before it stops decoding
at the line, so `SyncIdentity.protocolVersion` moved to 17 with it. The plan's
content is still the chat's `PLAN.md`, untouched by the record.

