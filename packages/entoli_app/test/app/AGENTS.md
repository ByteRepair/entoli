# App tests

The app layer's own tests. The shared harness and the fake clock rules are in
`packages/entoli_app/test/AGENTS.md`.

## Backing up and restarting

`FakeBackupHandoff` is the save dialog and the chooser a backup leaves and
arrives through. A save is written into a directory of the fake's own, where a
save dialog would have put it, and kept by name and path rather than counted,
since reading the file back is the only witness there is that Export did
anything. `scripted` is a path, staged by the test in a `tempDir()`.
A backup is written and read in an isolate, which neither `settleIo` nor the
tracked disk sees, so `settings_data_test.dart` waits for what each press
brings. It reads the restored chats through a `FileChatStore` of its own rather
than the app's, which caches which project each chat is in and was built before
the restore — the store a restart would build is the honest one to ask.

`FakeAppRestart` counts, and runs the `whileStopped` work it is handed — that
work *is* the restore, so a fake that swallowed it would leave every test
asserting on a data directory nothing had touched. **`AppRoot`'s own swap is not
covered**, and that is a known gap rather than an oversight: `AppSession.start`
reads the machine's data directory through `platform.dataDir()`, which a test
cannot point elsewhere without an environment variable it cannot set, and
pumping the real one would build the real backend and read `rootBundle` for the
prompt library. What is pinned is that a restore asks for a restart, that the
restore happens inside it, and that a refused one does neither.
