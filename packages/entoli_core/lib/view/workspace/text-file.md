# The text file view

The detail behind "The workspace explorer" in `AGENTS.md` — the view a
workspace text file opens in, its bar and preferences, and where that view
stops. Read it when changing `TextFileView`, its editor, the text/binary
boundary or `textViewLimit`.

A text file is the one thing a tap does not leave the app for. `TextFileView`
(`packages/entoli_core/lib/view/widgets/text_file_page.dart`) reads it off the
disk the listing came from and holds the draft, with its own bar. It knows
nothing of routes: whoever shows it passes the bar's way out, a notifier
saying whether there are unsaved edits, and what a file whose bytes are not
text does. The explorer shows it in its main view. `TextFilePage` is the same
view as a page of its own, under a `DiscardGuard`; `openTextFile` opens one
where the profile opens a linked instruction file or a chat a job's log. What
it edits is an `EditorDocument` (`view/widgets/editor_document.dart`): a
`FileDocument`, which holds the `Workspace` its path is in, or a
`DraftDocument` — text a page holds, a prompt — which opens straight into
editing and on Save is handed back to whoever opened it rather than written;
each saves itself (see "The editor's parts" in
`packages/entoli_core/lib/view/widgets/AGENTS.md`). Open in another app is a
file's alone. It opens as a preview: markdown rendered,
anything else as code — `re_editor`'s `CodeEditor` in `DocumentEditor`
(`view/widgets/document_view.dart`, the core shared with every other document
page), read-only and highlighted by the grammar `grammarOfFile` picks from the
name — the same thirty-one `code_grammars.dart` registers, found by a grammar's
alias the way a fence names one. Edit turns the editor writable (markdown
switches to its source), and the save is a plain write rather than through
`RenameWriter`, since a rename makes a new file and drops the mode an agent gave
its script, and would replace a linked CLAUDE.md that is a symlink with a file
of its own. Whether it is changed is measured against the controller's text, not
the file as read: the editor writes every line break as the file's first kind,
so a file of mixed breaks would otherwise read as edited before a key was
pressed.

The bar is icons — Save and Preview while editing, Edit while reading — and a
More menu holding Auto-correct (a phone's, while editing), Wrap lines, Text
size (a slider sheet, since a menu closes on every step), Copy and Open in
another app, so it fits a phone's width. It is an `EditorToolbar`: see
"The editor's parts" in `packages/entoli_core/lib/view/widgets/AGENTS.md`.
The title carries "•" while there is something unsaved, and leaving then asks.
Ctrl+S (Cmd+S on a Mac) saves, Ctrl +/-/0 size the text and Alt+W wraps.
Wrapping, text size and auto-correct belong to the user rather than the file,
so they are `EditorPreferences`, which `editorPreferencesProvider` holds and
the app keeps in `settings.json` (`SavedEditorPreferences`). Lines wrap by
default.

Not Monaco, which was asked for: its Flutter wrapper is a webview, and
`webview_flutter` has no Linux backend, so the one desktop this is developed on
would have had none — besides shipping several MB of Monaco's JS.
`re_editor` is pure Flutter from the authors of `re_highlight`, lays out only
the lines on screen, and highlights in an isolate.

The boundary between it and the hand-off is drawn twice, because a name is not
evidence. `looksTextual` goes by the extension alone — a known one, or none at
all, which is what `README`, `Makefile` and every dotfile have — and it is the
half the explorer can answer without a read. Not `package:mime` for that half:
its table has no entry for `py`, `go`, `yaml`, `ts`, `kt`, `rb` or most of what
a coding agent writes, and it calls `rs` an XML dialect. The bytes settle the
rest: `readTextHead` returns null for a NUL byte or a decode that fails, and the
explorer closes the view and hands the file off, so a `.log` the agent wrote as
a gzip ends up where it would have gone anyway. The More menu keeps that route out
for the files that *are* text, since a `.md` is often wanted in a real
editor.

`textViewLimit` (256 KB) is where the page stops showing a file. A workspace
holds logs with no upper bound on them, so only the head is read — enough to
tell text from binary — and a file past it gets a pane with two buttons: open it
in another app, or copy the whole of it, which is the one read of the full file
and happens only on that tap; the bar is empty then, the pane saying both. The
head is never shown on its own: it is not the
file, and an editor over it would cut the rest off on a save.
The cap falls on a byte rather than a
character, which is the one thing `readTextHead` has to undo before it decodes:
a rune cut in half is otherwise a file that reads as binary.
