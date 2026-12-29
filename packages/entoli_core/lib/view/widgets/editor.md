# The editor's parts

See `AGENTS.md` for the section index.

## The editor's parts

A `TextFileView` is given an `EditorDocument`, an `EditorKind` and a
`CompletionSource` (below). Each is an object that answers for itself, so the
view never asks which kind it holds.

The document is what is edited: a `FileDocument` or a `DraftDocument`
(`editor_document.dart`). It saves itself, reporting back through
`DocumentHost`, which the view implements: a file is written in place
(`savedInPlace`), a draft handed back to whoever opened it (`handBack`). It
says what Copy takes, and where on this device another app can open it
(`pathOnDevice`, null for a draft).

The kind (`editor_kind.dart`) is four parts, composed:

- `EditorToolbar` (`editor_toolbar.dart`) lists its buttons, each an
  `EditorTool` that says what it looks like now, or null for nothing, and acts
  through `EditorControls`, which the view implements. A new button is a new
  tool; an editor with fewer is a shorter list, as a message's Insert, Copy and
  Send are.
- `EditorLook` (`editor_look.dart`) is how the text is set: its font, its
  gutter and its padding, which go together. `CodeLook` is a code block's font
  with numbered lines; `ProseLook` a chat bubble's prose (`replyProseStyle`)
  with none.
- `EditorTyping` (`editor_typing.dart`) is how it is typed, and brings the
  More menu's items for changing it (`EditorKind.actions` adds them).
  `PreferredTyping` wraps and corrects as `EditorPreferences` say, offering
  Auto-correct and Wrap lines, with Alt+W for the wrapping. `ComposerTyping`
  always wraps and corrects, as the composer does, and offers nothing, so no
  kind can show a toggle that does nothing.
- `Caret` (`editor_caret.dart`) is where the caret starts: `Caret.start`, or
  `Caret.end` to carry on writing. It only moves the caret; the view scrolls
  to it once the editor is laid out.

`EditorKind.file` is a file's: code, its preferences, the caret at the start.
`EditorKind.prompt` is what `PromptEditor` opens a prompt or instructions in:
a file's buttons and typing, set as prose. `EditorKind.message` is a chat
message's: its own three buttons, set as prose, typed as the composer types,
the caret at the end.

A toggle out of the More menu, as a button in the bar, draws its on state in
the accent through its own `ButtonStyle`. An app bar's icon colour
(`appBarTheme.foregroundColor`) reaches its buttons through `IconTheme`, which
`IconButton` turns into one foreground colour for every state, so `isSelected`
alone showed nothing; a theme-wide fix cannot reach it, the bar overriding
that colour. Auto-correct is in the More menu, ticked there.

`re_editor` asks for its keyboard with auto-correct off and has no parameter
for it, so `KeyboardAutocorrect` marks a field that wants it and
`AutocorrectMessenger`, installed by the app's `EntoliBinding`, changes the
request on its way to the platform. It holds from the next time the keyboard
opens, which a tap on the button, being outside the field, closes.

## Autocomplete in the editor

`editor_completion.dart` gives `DocumentEditor` a completion menu the way a
customisable editor takes a completion provider, and the whole of it is that
one file. A `CompletionSource` is what a kind of text completes: asked with a
`CompletionRequest` (the document and the caret as an offset), it answers
`CompletionItem`s, each a row and the `TextEdit` taking it makes, and may
offer `CompletionStarter`s for the editor's Insert menu. It knows nothing of
the editor, so a source is a few lines over whole strings
(`TextEdit.between` turns a before and after into the one edit).
`EditorCompletion` runs a source against one `CodeLineEditingController`:
it asks again on every edit and caret move, holds the rows and the highlight,
turns offsets into the editor's line positions and applies the edit as one
replacement. Escape shuts the menu until the text or the caret moves.
`CompletionMenu` draws it, unfolding under the text.

The keys go through `CodeEditor.shortcutOverrideActions`: while the menu is
open `keyActions` puts up and down, return, tab and escape on it, and while
it is shut it is null, so every key is the editor's again. That is also why
it is ours and not `re_editor`'s own `CodeAutocomplete`, whose dismissal is
private, so escape and tab could not reach it. `re_editor` reads keys through
its shortcuts only on a desktop; a phone's menu is tapped. `TextFileView`
takes a source as `completions`, and the app's `PromptCompletions` is the one
there is (see "Shared UI" in `packages/entoli_app/lib/ui/widgets/AGENTS.md`).

While editing, `DocumentEditor`'s own `Focus` does not autofocus, since it
would win the focus from the editor under it and a draft, opened into
editing, would take no typing until clicked.
