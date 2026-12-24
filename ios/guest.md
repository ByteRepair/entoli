# The workspace inside the guest

How the iSH guest sees the workspace and the app's data directory, and what
stays read-only. See `AGENTS.md` for the iOS overview and `ish.md` for the
emulator.

## The workspace inside the guest

iSH has its own userspace filesystem (the fakefs the rootfs is unpacked into),
and the model is told the same masked view of the workspace Android's proot
guest gets: the project workspace is bound at `/root` (`bind_workspace` in
`ish_bridge.c`, a `realfs` mount — the same clean path proot's
`-b $home:/root` gives it), so the chat's own workspace is
`/root/chats/<id>`, `HOME` is `/root`, and the prompt says `~`. The prompt,
the file tools and the shell all read the mask from the same two members —
`IshShell.guestRoot` and `IshShell.homeFor` — the way they read the driver's
on Android, and `resolveWorkspacePath` translates `/root/...` back to the
host paths the app's own `dart:io` uses.

Beside the mask, the app's whole data directory is bound at its own absolute
host path (`bind_data_dir`, a second `realfs` mount), so a host-shaped path
still resolves inside the guest — the fallback spelling, not the one the
model is given. Both binds are made in `ish_session_init`, before the shell's
working directory is opened; a bind that does not land is logged and the
shell starts anyway. A realfs mount holds the directory it was made on, not
its path, so the workspace bind is made again when the directory at the path
is another one (its device and inode, not its name) — a workspace deleted
and made again — and `IshShell` makes the
workspace before each start, since there is nothing to bind otherwise.

The guest has one mount table for every session, so `/root` names **one
project at a time**. The data-dir bind is made once per process; the
workspace bind is made again whenever a session asks for a different
project. `IshShell` decides when that may happen (`_claimHome`): a command in
another project closes the bound project's idle sessions — their next
command starts cold, at the chat's own directory — and the bridge unmounts
the old `/root` (or, where a dying shell still holds it, shadows it with the
new one); a session or one-shot of the bound project still running makes
the other project's command fail with a "run this again" rather than move
`/root` under it. Chats of one project share `/root` freely. Per-project
guest paths were the alternative, and were not taken: `guestRoot` is one
value every caller (prompt, file tools, composer) reads without a project.

The rootfs itself is mounted once per process, at the first command. A Linux
installed where none was reaches the next command; a different one picked,
or the same one reinstalled, after the guest booted takes a restart —
`IshShell` refuses a command whose rootfs is not the one it booted with and
says so, and a reinstall in place is not something it can see. The fakefs root is mounted by
`mount_root(&fakefs, rootfsDir/data)` in `ish_bridge.c`'s `ish_boot`, the
way the app's own boot mounts `<root>/data` (`fakefs_mount` asserts the
source ends in `data` and derives the sibling `meta.db` from it).

iSH's `iosfs` (`mount -t ios`) is the mechanism for a user-picked external
folder, the Files-app picker a `UIDocumentPickerViewController` presents. It is
not used here: the agent's workspace is the app's own data dir, which needs none
of that. It is reserved for a future optional feature, and reusing it would mean
substituting Entoli's own view controller for the `currentTerminalViewController`
iSH's shell expects as the picker's presenter.

**A guest's file lock never reaches the host.** iOS kills an app suspended
while it holds a lock on a file in an App Group's container (`0xdead10cc`),
which is where the workspaces are, and a guest program may hold one for as long
as it runs. The fork keeps `flock` in the guest's kernel, as `fcntl` locks
already were; `tests/arm64/fs/run-flock.sh` there checks it from the host. The
guest knows a file by its mount, so a lock taken under `/root` does not exclude
one taken through the host path. The rootfs's own database does lock on the
host, and may only because it is outside the App Group.

**What the app keeps read-only stays read-only in the guest.**
`Shell.start`'s `readOnly` list — a chat's `resources/`, the skills and agents
directories (see "A whole Linux under proot" in
`packages/entoli_shell/lib/AGENTS.md`) — is bound read-only at each one's own
host path (`bind_read_only`, through `ish_session_init`'s `read_only`), over
the data-directory bind
that already reaches it: the longer mount point wins the lookup. Upstream
records `MS_READONLY_` and only ever shows it in `/proc/mounts`;
a commit on the fork's `linuxkit` branch makes the generic filesystem layer
refuse a write,
create, unlink, rename, link, mkdir, rmdir, `chmod` or truncate through such a
mount with `EROFS`. The host's modes refuse most of that already, since a
realfs mount calls the host's own `open`; what the mount adds is `chmod`, which
the owner may always do and the guest's root otherwise would.
