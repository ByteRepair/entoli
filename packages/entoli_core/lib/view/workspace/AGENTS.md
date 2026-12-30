# The workspace explorer

A workspace is where the agent's work lands. `WorkspacePage`
(`workspace_page.dart`, opened by `openWorkspace`) shows one: the chat's own
`workspace/` or the project's shared one, resolved by whoever opens it. It is
laid out the way the chat page is, in a `SidePanelFrame`. The sidebar is the
workspace as a tree, and the main view is the file picked from it, in
`TextFileView`. A folder's tap opens or closes it in the tree and leaves the
main view alone; only a file changes what the main view shows. Wide, the tree
is docked beside the file. Narrow, the tree is the page and a file opens in
front of it, back returning to the tree (`SidePanelNarrow.page`, as settings
has it). Leaving a file with unsaved edits asks first: for another file, for
the tree, or out of the page. Beside the docked tree the editor has the width
to spread its More menu over its bar as buttons (`TextFileView.spreadMenu`);
narrow, it keeps the menu.
The header and the bar under it are the core's `SidePanelHeader` and
`SidePanelBar`, which the providers editor's sidebar is built from too.

The sidebar's header is the way out and the title, and nothing else. Under
it is a bar for what acts on the root, which has no row of its own: New
folder, New file, Select, and Show in the file manager where there is one; while
selecting, the same bar cancels, says how many are picked and holds what
acts on them. It is at the top, under the header, rather than under a long
tree. New folder, New file and Select are icons, named by their tooltips. An
entry's own actions are in its ⋮ menu, each item with its icon: a file's
Open in another app, a folder's New folder, New file — empty, opened in the
view, refused where the name is taken — and Show in the file manager, and
Rename, Share and Delete where they lead anywhere.

The pieces each own one thing. `WorkspaceTree` (`workspace_tree.dart`, a
`ChangeNotifier` with no widget in it) is the explorer's state: each folder's
`WorkspaceNode`, read the first time it is opened and never ahead; which
folders are open; the open file; and the selection. A folder opens once its
read has landed, so it unfolds whole and no spinner shows: a local read is
quicker than one would be worth. Another device's opens at once, over a
spinner until its read lands. A read a later one of the same folder
overtook lands nothing, since it lists what was there before. A re-read after a delete
or a new folder keeps every entry still there as it was, open with what it
held. `WorkspaceTreePanel` (`workspace_tree_view.dart`) draws it as nested
`WorkspaceBranch`es, each an entry and, for a folder, what it holds, under an
`Unfold` of its own (see "Shared UI (the core's widgets)"), so a folder unfolds
its children and folds them away, and nothing is built for a folder folded shut. The rows ask for anything that touches the disk or leaves the app through
`WorkspaceActions`, which the page implements. That is also where they learn
what to offer: whether anything may change, whether there is a share sheet,
and the file manager's name.

Long-press, or Select in the bar, starts a selection. A checkbox
takes the place of each row's end (its menu), the icons staying so the tree
still reads; the bar says how many are picked and holds Delete, and Share
where there is a share sheet; its ✕ cancels. A row's tap picks
it, and a folder's chevron is a target of its own that still opens and
closes it. Any entry anywhere can be picked. A folder picked is everything
in it picked, unpicking it unpicks everything in it, and its checkbox is a
dash while only some of what it holds is. The selection is kept as the
smallest set of paths that says this — a folder picked stands for what is
in it, nothing inside it listed too — so a folder folded shut and opened
again shows what was picked in it, and Delete and Share get no path inside
another. A folder whose entries were all picked one by one shows as picked
but stays those entries: the tree only knows what it last read, and a Delete
must not take a file written into the folder since. Android's share staging numbers a name
that two picks from different folders share. New folder and Select are
offered once the root has been read; a re-read of the root that fails keeps
the listing it had, the failure above it.

Rename asks for the new name and refuses one already taken in that folder,
or one with a slash, which would be a move; a change of case alone goes
through, since on a disk that ignores case the new name finds the entry
itself. `WorkspaceTree.moved` carries everything held by path across — the
node, open with what it held, the open file, the selection.
The open file goes with it: the editor is keyed per open rather than per
path, so a rename moves it to the new path with what was typed in it.

`readOnly` is the explorer for files that are someone else's: a chat shared
from elsewhere, in the web viewer. It browses and opens and changes nothing —
no New Folder, no selection, no Delete, and a text file opens with no Edit. A
row keeps its menu only while it has something left in it. What an empty
folder says is the caller's (`whenEmpty`): the viewer's says the chat was
shared without its workspace.

The default project's is reached from the sidebar instead, from the slot beside
the project switcher that a named project fills with its settings gear. The
default project has no settings page — it cannot be renamed or deleted, which is
most of what a named project's holds — and the workspace is the only other thing
such a page would have held, so the button goes straight there. It was under app
settings before, which put one project's workspace somewhere none of the others
were.

A project's workspace holds a `chats/` folder, since a chat's own workspace is a
folder inside it. That is the layout rather than something the explorer draws:
the same folder is what the chat settings page opens directly, and what the
agent's `HOME` points at from a command.

What the files are in is a `Workspace` (`model/workspace.dart`), and the
explorer and its editor reach them through nothing else: `LocalWorkspace`,
this device's disk and the default; `GuardedWorkspace`, a skill's folder,
unlocked for each write; or the app's `RemoteWorkspace`, a mirrored chat's
files on its home device. Where `isOnDevice` is false no other app can be
handed a path, so Open in another app, Share and the file manager go, and a
file that is not text says so in the view. `banner` is the caller's strip
saying whose device the files are on: over the open file, or over the tree
where that is the page.

Listing, making a folder, renaming and deleting (`Workspace`'s `list`,
`createFolder`, `rename` and `deleteEntries`) are the same code on every
platform and are offered wherever the explorer is. A typed
folder name is sanitised by `safeRelativePath` like anything else joined onto a
workspace — `../` is a name a folder can be asked for. Deleting looks each path
up rather than trusting what the listing said it was, and asks first; it, and
sharing where there is a share sheet, are on an entry's own row menu as well as
on a selection.

The text file view — `TextFileView`, `TextFilePage`, `openTextFile`, the
editor document, the bar and its preferences, the text/binary boundary and
`textViewLimit` — is in
`packages/entoli_core/lib/view/workspace/text-file.md`. Read it for how a text
file is read, edited and saved, the grammar it is highlighted with, its
keyboard shortcuts, and where the page stops showing a file.

Everything else the page can do is `FileHandoff`'s, and every route is gated
the way `Shell.canRunCommands` gates the agent's commands. What each platform
answers is in `packages/entoli_files/lib/AGENTS.md`, "The hand-offs".

`canShare` is false on a platform with no share sheet to hand an entry to,
which is what takes Share off a desktop's rows — Delete stays, since deleting
is the filesystem's rather than a route out of the app.

Coming the other way, an `IncomingFile` is deliberately **not** its bytes. A
batch arrives with as many files as its source chose to send and then waits on
screen while the user picks a workspace, so held as buffers it is a video's
worth of heap for as long as that takes — and on a phone, long enough to be
killed for it. What each one holds instead is whatever its own source already
had: `IncomingStaged` on Android is the copy `FilesChannel` already made. A
restore's `_RestoredFile` (`packages/entoli_app/lib/data/backup.dart`) is the
other, a zip member read once as it is written.

`writeIncoming` makes room and hands over a target; `writeTo` decides what
putting it there means. That split is where the traversal boundary lives —
`safeRelativePath` runs once, before dispatch, so no variant can open a hole in
it — and it is why the writes stay sequential: doing them at once would put
every file's bytes in memory together, which is the whole thing being avoided.
