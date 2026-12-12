# The app's languages

The interface is in the language of Settings > General > App Language, which
is the system's unless one is picked. `AppLanguage` lists them.

**The words are in CSVs, one per language**: `l10n/en.csv` and `l10n/el.csv`,
each row a key and what it says, as `common.deleteName,"Delete {name}?"`. The
core's are in `packages/entoli_core/l10n/`, the app's in `l10n/` and the
viewer's in `packages/entoli_share_viewer/l10n/`. `dart run slang` in that
package turns them into the typed `Translations` (untracked, and one of
`tool/prepare.sh`'s steps), so run it after editing one.

- English is what a language with no row for a key falls back to; one whose
  words are too long for where they are drawn is left without the row. A row
  with nothing after the comma is not that: it says "null".
- A count is two rows, `common.files.one` and `.other` (or whichever forms the
  language has), read as `tr.common.files(n: 3)`. A literal `{` is `\{`.
- In a widget it is `context.tr.common.save` (`view/translation.dart`), which
  rebuilds when the language changes. Where there is no context it is
  `translationProvider` (`transcript/translation.dart`), as `ref.read` or an
  activity's `reader.tr`; a plain function takes a `Translations tr`. The app's
  words are read off the same `tr`, through the extension in
  `packages/entoli_app/lib/core/l10n/translation.dart`, which a file using them
  imports.
- A value goes in by name, `tr.common.deleteName(name: name)`, never by
  joining two phrases: another language orders them differently.
- **What is drawn later holds a `Phrase`**, `Phrase((tr) => tr.common.save)`:
  a menu item's title, a map of options. An enum's label is a getter of one,
  since a constant cannot hold it. It is `said(context.tr)` where it is drawn.
  One that may also hold a name or an error's own text holds a `Verbatim`.
- A `Phrase` in a string is its English: `"${kind.label}"` is for the model
  and the log, never for the screen.
- **Only what the user reads is translated.** Not a prompt, a tool's result or
  anything else the model reads, not a log line, not an exception's text, not
  what a user or a model wrote, not a name (Entoli, Omada). A running turn's
  status is sent to paired devices in English and translated where it is
  drawn (`WaitingTrailing`), from the statuses it lists.

Adding a language is a CSV in each of the three, an `AppLanguage`, and its
code in `CFBundleLocalizations` in both Apple `Info.plist`s. One slang has no
plural rule for is given one in `_pluralsOf`, or every count logs an error.
