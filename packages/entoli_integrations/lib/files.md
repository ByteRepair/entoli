# External Files

The detail behind "External Files" in
`packages/entoli_integrations/lib/AGENTS.md` — the one contract both phones
answer, the iOS bookmark and the Android tree URI, how a path crosses and what
a failure is worded as. Read it when changing External Files on either phone.

## External Files

`pigeons/external_files.dart` is the one contract both phones answer, being
asked the same, with one Dart class over it (`PhoneFiles`). A path crosses as
the names below the picked folder, so neither side splits on a separator,
and a failure crosses as a code the Dart side words for the agent
(`not-found` is the core's `NothingAt`).

On iOS a folder is picked with `UIDocumentPickerViewController` for `.folder`
and kept as a bookmark, which carries its security scope: every call
resolves it and opens the scope for the call's length. Every read and write
goes through `NSFileCoordinator`, which is what has a file provider download
a file that is only a placeholder, and runs on a concurrent queue of its
own (a pool of four threads on Android), so one slow download holds up
nothing else. A file iCloud has not downloaded may be listed as
`.name.icloud`; it is named as itself, and every other hidden file left out.
A stale bookmark still resolves, and is not refreshed: a folder that stops
opening is the user's to pick again.

On Android a folder is an `ACTION_OPEN_DOCUMENT_TREE` tree URI whose grant is
taken persistent. The Storage Access Framework addresses a document by id, so
a path is walked by display name one folder's children at a time, and
writing makes the folders it is missing. The picker answers through the
activity (`ActivityResultListener`), and a picker the activity takes with it
is answered as cancelled. A removed folder's grant is not released: Android
keeps up to 128 at once (512 from Android 11), and a folder picked again
reuses its own.
