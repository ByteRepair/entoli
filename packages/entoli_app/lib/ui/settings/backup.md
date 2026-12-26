# Backing it all up

The Data category is two buttons: Export writes the whole data directory as one
zip, Import replaces the whole data directory with one and starts the app again
on what was restored. `domain/backup.dart` is the format, `BackupHandoff` is how
the file leaves and arrives, and `AppRestart` is what makes a restore land.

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
store rather than in `settings.json`: `sync/` is the one directory a backup
skips, so a secret behind it is out of every export, where a key in a JSON
file the format carries by default would ride in all of them. What a backup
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
and for a second one: proot's
mode-0000 bind stubs (see `tree_ops.dart`) sit inside it, and `dart:io` cannot
list a mode-0000 directory, so a walker that reached one would throw. The
directory a restore replaces goes through `removeTree` rather than a plain
recursive delete, so the stubs a skipped `rootfs/` leaves behind go with it —
the same `removeTree` the rootfs stores use, so the one function that knows how
to delete a stub-bearing tree is the one the restore reuses.

**A link is followed only into a project's workspace.** One that lands
anywhere else — out of the data directory, into `sync/`, or nowhere — goes in
as the link and nothing it leads to, and the restore puts the link back
(Windows lets a user make one only with a privilege they often lack, so there
it is a line and no link). Where it lands is its real path against the data
directory's, resolved once, since the data directory may itself sit under a
link. The zip writes a link as a Unix `zip` does, target as content and
link type in the mode; `linkTargetOf` reads it back, since the encoder marks
every zip MS-DOS and its own decoder then finds no link in one.

**A restore is unpacked beside the data directory and swapped in.** The members
go into `<dataDir>.restoring`, the `machineLocalFiles` are copied across from
the live directory, and the migrations run there; then two renames put the live
directory at `<dataDir>.replaced` and the restored one in its place, and the
replaced tree is deleted. Until the first rename nothing of the data directory
has been touched, so a restore that fails on the way — a member that will not
write, a full disk, a backup file that went away — leaves the app exactly as it
was rather than half cleared. A process killed between the two renames leaves
no data directory beside a whole `.replaced` one, which `AppConfig.load` renames
back; leftovers of either name are cleared by the next restore before it
starts. The sibling is what makes the swap a rename: one filesystem, no copy.

`AppConfig.machineLocalFiles` are the top-level files a backup skips and a
restore leaves where they are, one list both read so the two cannot drift.
It is `instruction_files.json`, which holds paths on this machine (see
"Workspace instructions" in `packages/entoli_core/lib/agent/memory/AGENTS.md`) that
name nothing on another, `integrations.json`, `mcp_versions.json` and
`imports.json`, the ledger of what this machine imported from other agent
tools (`packages/entoli_core/lib/store/import/AGENTS.md`); restoring an older
backup should not unlink what was linked since or forget what was imported.

It was one JSON document holding every file first, and that is worse on every
count that matters. Text in JSON is escaped inside a string inside an array,
binary costs a third more as base64, and nothing compresses, where deflate takes
`conv.jsonl` to a fraction of itself. The one thing JSON was better at, saying
what the document is before anything is deleted for it, a member gives back.

Both directions stream, so a backup costs disk rather than memory.
`writeBackup` walks the data directory into a `ZipFileEncoder` (`zipTo`, the
walker the workspace share uses too), a member read and compressed at a time.
`BackupHandoff.save` takes a name and a writer rather than a file: the desktop
asks where first and the writer zips straight there, so nothing is written
twice and nothing at all on a cancel, which `save` answers false and the page
then says nothing; Android writes to a temporary directory and shares from it.
`openBackup` decodes the picked file's directory alone and leaves the members in
it; the restore opens it again by path on an isolate of its own — an open file
does not cross — and decompresses each member straight into its target file,
so a large one holds up no frames; `writeBackup` compresses on one the same way.
The file stays open until `Backup.close`, which the settings page owes whether
or not the user agreed. A backup saved inside the data directory needs nothing
special: the restore reads every member before the swap touches the directory.

That member is `backup-meta.json`, holding the format name, the version and when
the backup was made — meta about the backup rather than a file of the data
directory, which is what the name says. ZIP's own comment field would have
carried it, and `archive` writes one, but reading it back means reaching into
`ZipDecoder.directory` and it is decoded as latin-1; a member is read through
the same API as everything else and is there for whoever opens the file. A data
directory holding a file of that name would have it shadowed, and nothing
creates one.

**A restore replaces.** A merge would leave a chat deleted before the backup was
made alive again beside one written after it, which is not what "restore" means.
So the parse comes first and refuses everything it can — not a zip, no manifest,
another format, a newer version — before `restoreBackup` has deleted anything.
The write itself is `writeIncoming`, which is where a path from outside is made
safe to join onto a directory, and an archive member is an `IncomingFile` for
real: bytes not read yet, read once, consumed by the write. That is what
`IncomingFile` being abstract rather than sealed was for.

**The restore runs with no session over the files**, which is why it rides
inside the restart as `whileStopped` rather than happening before it. Everything
that writes to the data directory belongs to the session — a turn, the
half-hourly sweep that *deletes chats*, a checkpoint on its one-second timer —
so stopping the session is the only thing that covers all of them, where a check
against `runningTurns` covers one and goes stale the moment it is read. The
running-turn refusal is still there, but as a courtesy: killing someone's turn
without saying so is the rude way to do the same thing.

**Then the app is built again, and that is the whole of the other half.** The
app is full of things read out of the data directory exactly once — settings
served from memory by `Documents`, the `PromptLibrary`, a live session per chat,
the store's idea of which project each chat is in. Telling each of those to look
afresh was the first version, and it is a
list that has to grow every time something new is read at startup and is
silently wrong when it does not: the reload the user notices missing is the one
nobody remembered to add. So `AppRestart` rebuilds instead, and everything that
was reading the old files is thrown away with the container that held them. It
is also what let `ChatRepository.importBackup` go — its body was that same list,
written out by hand and already two entries long.

Nothing in Flutter re-runs `main` — hot restart is the VM's, and only where
there is a VM service to ask — so `AppSession` is `main`'s work made into a
thing that can be done twice, and `AppRoot` is the widget that does it. With
work to do in between it goes down to nothing first and shows a spinner; with
none it keeps the old session on screen until the next is ready and drops it in
a post-frame callback, since disposing a container the widgets reading it are
still mounted against is disposing it under them. Either way the scope is keyed
on the session, so nothing below is reused. `AppRelaunch` is the mutable relay
in between, because the first session is built before there is a root to ask —
`main`'s doing rather than an accident, since a root that booted itself would
hand the platform's splash a blank frame to cover. Unwired it does nothing at
all, `whileStopped` included, so the failure mode is a restore that never starts
rather than one with nobody left to finish it.

What a restart costs is worth knowing: every `LlmClient`, every session and the
prompt library are built again, and the sidebar reopens with nothing selected.
That is the price of not maintaining the list, and it is paid once, by someone
who has just asked for their data to be replaced.

`BackupHandoff` is a port of its own rather than two more members on
`FileHandoff`: that one is the workspace explorer's, and its per-platform
capability flags are what the explorer's toolbar draws itself from — a backup
asks none of those questions, because every platform has somewhere to put a file
and a chooser to get one back. Each platform's answer is "A backup's way out"
in `packages/entoli_files/lib/AGENTS.md`.
