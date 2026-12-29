# Backing it all up

The Data category's backup is two buttons: Export writes the whole data
directory as one zip, Import replaces the whole data directory with one and
starts the app again on what was restored. `data/backup.dart` is the format,
`BackupHandoff` is how the file leaves and arrives, and `AppRestart` is what
makes a restore land.

**The members are the files.** Each one is at the path it has under the data
directory, in its own bytes, so a backup opens in any file manager and a
conversation reads as itself. The layout is the format: a directory that grows a
new kind of file is backed up without `backup.dart` being told about it, which
is the same bargain `conv.jsonl` makes.

That bargain is also why the voice models are not in the data directory: three
hundred megabytes of bytes that can be fetched again would be in every export,
and a restore would drag them between machines and delete whatever was already
downloaded. Keeping them outside is what makes both false, rather than an
exception in here that someone has to remember — see "Where the models live".

It is also why the provider API keys and the TURN password live in the secret
store rather than in `settings.json`: `sync/` is the one top-level directory a
backup skips, so a secret behind it is out of every export, where a key in a
JSON file the format carries by default would ride in all of them. What a backup
costs the user is stated plainly — restoring onto another device does not
bring the keys, and they are typed again where the store is local to it (the
keyring is a machine's own). Unless the user asks: **Include provider keys**,
a switch under the two buttons and off by default (`backupProviderKeys`), puts
each provider's key in the zip as `backup-keys.json`, a member beside the
manifest rather than a file of the data directory, and a restore hands them to
the secret store once the files are back. The switch says what it costs:
anyone holding the file can spend the keys. **Include MCP server secrets**
(`backupMcpSecrets`) is the same for the servers' headers and variables, as
`backup-mcp-secrets.json`; a server's sign-in is never among them (see "What
travels" in `packages/entoli_core/lib/agent/mcp/AGENTS.md`).

A per-project `rootfs/` is the one re-fetchable tree that may still live under
the data directory, left by a build whose built-ins kept their own living
filesystem there beside the chats; nothing writes one now. `writeBackup`'s
`skipDir` leaves it out for the same reason the voice models are outside it,
and for a second one: proot's mode-0000 bind stubs (see `tree_ops.dart`) sit
inside it, and `dart:io` cannot list a mode-0000 directory, so a walker that
reached one would throw. The directory a restore replaces goes through
`deleteTree` (`packages/entoli_shell/lib/entoli_shell.dart`) rather than a
plain recursive delete, so the stubs a skipped `rootfs/` leaves behind go with
it — it wraps the `removeTree` the rootfs store deletes with, so the one
function that knows how to delete a stub-bearing tree is the one the restore
reuses.

**A link is followed only into a project's workspace.** One that lands anywhere
else — out of the data directory, into `sync/`, or nowhere — goes in as the
link and nothing it leads to, and the restore puts the link back (Windows lets
a user make one only with a privilege they often lack, so there it is a line
and no link). Where it lands is its real path against the data directory's,
resolved once, since the data directory may itself sit under a link. The zip
writes a link as a Unix `zip` does, target as content and link type in the
mode; `linkTargetOf` reads it back, since the encoder marks every zip MS-DOS
and its own decoder then finds no link in one.

**A restore is unpacked beside the data directory and swapped in.** The members
go into `<dataDir>.restoring`, the `machineLocalFiles` are copied across from
the live directory, and the migrations run there; then two renames put the live
directory at `<dataDir>.replaced` and the restored one in its place. Until the
first rename nothing of the data directory has been touched, so a restore that
fails on the way — a member that will not write, a full disk, a backup file
that went away — leaves the app exactly as it was rather than half cleared. The
replaced tree is left for the next launch, whose `recoverRestore` deletes it —
or renames it back, where a process killed between the two renames left no data
directory beside a whole `.replaced` one. `recoverRestore` runs as the session
starts, before `AppConfig.load` reads the directory; leftovers of either name
are cleared by the next restore before it starts. The sibling is what makes the
swap a rename: one filesystem, no copy.

`AppConfig.machineLocalFiles` are the top-level files a backup skips and a
restore leaves where they are, one list both read so the two cannot drift. It
is `instruction_files.json`, which holds paths on this machine (see "Workspace
instructions" in `packages/entoli_core/lib/agent/memory/AGENTS.md`) that name
nothing on another, `integrations.json`, `mcp_versions.json` and
`imports.json`, the ledger of what this machine imported from other agent tools
(`packages/entoli_core/lib/store/import/AGENTS.md`), with the
`imports.json.corrupt` copy a ledger that would not read leaves beside it;
restoring an older backup should not unlink what was linked since or forget
what was imported.

It was one JSON document holding every file first, and that is worse on every
count that matters. Text in JSON is escaped inside a string inside an array,
binary costs a third more as base64, and nothing compresses, where deflate takes
`conv.jsonl` to a fraction of itself. The one thing JSON was better at, saying
what the document is before anything is deleted for it, a member gives back.

Both directions stream, so a backup costs disk rather than memory.
`writeBackup` walks the data directory into a `ZipFileEncoder` (`zipTo`, the
walker the workspace share uses too), a member read and compressed at a time,
on an isolate of its own. `BackupHandoff.save` takes a name and a writer rather
than a file: the desktop asks where first and the writer zips straight there,
so nothing is written twice and nothing at all on a cancel, which `save`
answers false and the page logs as `Cancelled` with no notice; the phones write
to a temporary directory and hand it on, the directory deleted once the
hand-off is done. `openBackup` decodes the picked file's directory alone on an
isolate of its own — names, sizes, the manifest and any secrets, and no
member's bytes — and closes the file before it returns, so the file is closed
by the time `Backup` exists. The restore opens it again by path on an isolate
of its own — an open file does not cross — and decompresses each member
straight into its target file, so a large one holds up no frames; `writeBackup`
compresses on one the same way. A backup saved inside the data directory needs
nothing special: the restore reads every member before the swap touches the
directory.

That member is `backup-meta.json`, holding the format name, the version and when
the backup was made — meta about the backup rather than a file of the data
directory, which is what the name says. ZIP's own comment field would have
carried it, and `archive` writes one, but reading it back means reaching into
`ZipDecoder.directory` and it is decoded as latin-1; a member is read through
the same API as everything else and is there for whoever opens the file. A data
directory holding a file of that name would have it shadowed, and nothing
creates one.

**A restore replaces.** A merge would leave a chat deleted before the backup
was made alive again beside one written after it, which is not what "restore"
means. So the parse comes first and refuses everything it can — not a zip, no
manifest, another format, a newer version — before `restoreBackup` has deleted
anything. The write itself is `writeIncoming`, which is where a path from
outside is made safe to join onto a directory, and an archive member is an
`IncomingFile` for real: bytes not read yet, read once, consumed by the write.
That is what `IncomingFile` being abstract rather than sealed was for.

**What the restore then does to the app** — no session over the files, the app
built again rather than told to reload — is in
`packages/entoli_app/lib/ui/settings/backup-restart.md`.

`BackupHandoff` is a port of its own rather than two more members on
`FileHandoff`: that one is the workspace explorer's, and its per-platform
capability flags are what the explorer's toolbar draws itself from — a backup
asks none of those questions, because every platform has somewhere to put a file
and a chooser to get one back. Each platform's answer is "A backup's way out"
in `packages/entoli_files/lib/AGENTS.md`.
