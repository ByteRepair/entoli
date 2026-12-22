# The platform halves

`packages/entoli_app/lib/core/platform/` builds each platform's implementation
of the core's interfaces and holds the ports `main` binds.

## Putting the update in place

Cross-platform rules — the tag, `versionIsNewer`, the switch and when the
check runs — are in "The automatic update" in
`packages/entoli_core/lib/model/AGENTS.md`. `DesktopUpdater` is one class for
the three desktops — tag, compare, download — and only putting a build in
place differs, each platform's own notes: "Self-update" in `macos/AGENTS.md`
and `windows/AGENTS.md`, and the updater's paragraph in `tool/linux/AGENTS.md`.

The Linux download stages beside `$APPIMAGE` (one filesystem, so the rename
is atomic); the macOS DMG and the Windows MSI stage in the cache's `updates/`,
and only the macOS `.app` copy (`.entoli-`-prefixed) sits beside the bundle it
will swap into.
