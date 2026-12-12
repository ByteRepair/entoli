# The user's iCloud

`entoli_cloud` is the adapter for the core's `CloudBoard`
(`model/sync/cloud_board.dart`): short notes by name, in the private CloudKit
database of the user's own iCloud account. What the notes say is the app's;
see "Meeting through iCloud" in `packages/entoli_app/lib/data/sync/AGENTS.md`.

**One record type in a zone of its own.** Every note is a `Note` record named
by the note, its text in `encryptedValues["text"]`, in the zone `Sync` of the
container `iCloud.io.byterepair.entoli`. Reading is the zone's changes from
the beginning, which needs no index in the schema, so there is nothing to keep
in step there but that one type. CloudKit makes it by itself in the
development environment; **it has to be deployed to production in CloudKit
Console before a release can write a note.**

**`encryptedValues` is end-to-end only with Advanced Data Protection on.**
Otherwise Apple holds the keys, so no note may hold a secret.

**A change is heard from `CKSyncEngine`**, which subscribes to the database
and takes the silent push itself. It is given no state and nothing to send:
reads and writes are plain database calls, since the engine makes its own time
to run them and a device waiting for an answer cannot. A push may launch or
wake a suspended iOS app, which is held in a background task while Dart acts
on it, up to the half minute iOS allows.

**A build not signed for CloudKit ends on touching `CKContainer`**, so
`isSupported` reads the process's own entitlements first on macOS, where an
ad-hoc build has none. An iOS build is always signed with
`Runner.entitlements`.
