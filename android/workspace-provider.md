# The workspaces in the Files app

How `WorkspaceProvider` puts the workspaces in the Files app and every
picker, with no engine running. See `AGENTS.md` for the Android overview.

## The workspaces in the Files app

`WorkspaceProvider` is a `DocumentsProvider`, which puts Entoli in the Files app
and in every picker that asks for a file or a folder — the mechanism a cloud
drive uses to appear there. Exported behind `MANAGE_DOCUMENTS`, a permission
only the system's document UI holds, so nothing queries it directly: an app gets
the URI the user picked through that UI and nothing besides, and
`FLAG_SUPPORTS_IS_CHILD` is what lets them pick a whole workspace rather than one
file at a time.

**Writable, as iOS's is.** What Files or a picker adds, edits or deletes
inside a workspace lands in it: `createDocument` makes the file or folder (a
taken name gets ` (n)`, as DocumentsUI's own providers do), `openDocument`
opens in whatever mode was asked, and `deleteDocument` removes the item. The
workspace, its `chats/` and the chats' own folders are the app's and cannot be
deleted, and `chats/` takes nothing new, since it holds the chats and only
them. Nothing is renamed or moved: a document id is the item's path. A delete
removes a link rather than what it points at, and does not follow links inside
a folder, since one can point out of the workspace.

**The tree is the on-disk layout, not a view of it.** The root is every project,
which is what `projects/` holds; a project's children are its shared
`workspace/` and, named by title, the folder each of its chats works in — those
being folders inside that workspace rather than beside the conversations, so
opening the shared one reaches them too. A workspace is a directory called
`workspace`, so it is named by the word the explorer uses; a chat's is named by
the title in its `state.json`, which lives with the conversation rather than in
the folder named after it.

A document id is either a project — `:` for the root, `:<name>` for one — or a
path relative to the data directory, which is what every file in a workspace is.
Neither can be read as the other: a real path always starts `projects`.
`WORKSPACE_DEPTH` is the whole of what a path can reach — it has to name
`projects/<name>/workspace` before anything under it resolves, so `chats/`, with
`conv.jsonl`, `resources/` and `subagents/` in it, and `settings.json` beside
them, are not in the tree and cannot be asked for. `projectOf` holds a project
id to `AppConfig.projectDir`'s rule for the same reason, and why both are needed
is worth saying: a tree grant lets the app holding it compose ids of its own, so
`:..` is an id that arrives rather than one that was handed out.

Kotlin's `isProjectDir` is Dart's `isProjectName` bar its refusal of `default`:
Dart calls the default project `null` and has no use for the string, where here
it is a directory like any other. It also refuses the directories of the
built-in projects whose workspace is not shared, which is what keeps an
anonymous chat's scratch out of the tree: a chat that must not reach past itself
is not one whose scratch the Files app browses. A built-in that shared its
workspace would be in the tree like any other project, and out of the set. The
set (`UNBROWSED`) is restated in `WorkspaceProvider` beside `DEFAULT`, by hand,
for the reason nothing from Dart is running when this is asked.

A data directory a release has yet to migrate reads as empty here. Migrating is
`migrations.dart`'s and happens the next time the app is launched, so an update
that moves a workspace leaves the Files app showing nothing until then; doing it
from here would be a second copy of that chain with no engine running to check
the result.

Paths are then resolved canonically and checked against the workspace they came
out of, on a listing as well as on an open. The agent's own commands run in these
directories, so a link to the data directory is something it can be told to leave
behind, and following one would hand over exactly what the shape check exists to
keep out of reach.

**Nothing of Dart is running when any of this is asked** — the Files app starts
the process by querying — so the data directory is found with
`PathUtils.getDataDirectory`, the call `getApplicationDocumentsDirectory` itself
makes, and a chat's name is read out of its own `state.json`. Reading those
behind the app's back is safe for the reason the documents are written through a
rename: there is no half-written one to catch. It is also why the layout is read
rather than indexed: a `workspaces.json` beside it would be a copy to keep in
step, and a chat moved by hand would stop being in the project it was moved to.
