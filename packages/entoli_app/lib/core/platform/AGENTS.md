# The platform halves

`packages/entoli_app/lib/core/platform/` builds each platform's implementation
of the core's interfaces and holds the ports `main` binds.

## The automatic update

Cross-platform rules (tag, `versionIsNewer`, switch, download check, when the
check runs) are in "The automatic update" in
`packages/entoli_core/lib/model/AGENTS.md`. `DesktopUpdater` is one class for
the three desktops — tag, compare, download — and only putting a build in
place differs, each platform's own notes: "Self-update" in `macos/AGENTS.md`
and `windows/AGENTS.md`, and the updater's paragraph in `tool/linux/AGENTS.md`.

It stages under `.entoli-` beside the AppImage or the bundle it swaps into,
and on Windows in the cache's `updates/`.
