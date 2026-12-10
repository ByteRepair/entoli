# The app's languages

The interface is in the language of Settings > General > App Language, which
is the system's unless one is picked. `AppLanguage` lists them; a
`Translation` says a `Phrase` in one.

**What the interface says is a member of a phrase enum**, holding its words
in every language: `deleteName("Delete {name}?", greek: "…")`. English is
required and is what a language with no words of its own for a phrase falls
back to; one whose words there are too long for where it is drawn is left
without them. `test/core/translation_test.dart` fails on a phrase whose
placeholders differ.

- The core's enums are in `phrases/` here, one file to a subject, the app's
  in `lib/core/l10n/phrases/` and the viewer's in its `phrases.dart`.
  `CommonPhrase` is what several subjects say.
- In a widget it is `context.tr(CommonPhrase.save)` (`view/translation.dart`),
  which rebuilds when the language changes. Where there is no context it is
  `translationProvider` (`transcript/translation.dart`), as `ref.read` or an
  activity's `reader.tr`; a plain function takes a `Translation tr`.
- A value goes in by name, `tr(CommonPhrase.deleteName, {"name": name})`,
  never by joining two phrases: another language orders them differently. A
  count is `tr.count(n, one, other)`.
- **A constant holds the `Phrase`** — an enum's label, a menu item's title, a
  map of options — and is translated where it is drawn. One that may also
  hold a name or an error's own text holds a `Verbatim` for it.
- A `Phrase` in a string is its English: `"${kind.label}"` is for the model
  and the log, never for the screen.
- **Only what the user reads is a phrase.** Not a prompt, a tool's result or
  anything else the model reads, not a log line, not an exception's text, not
  what a user or a model wrote, not a name (Entoli, Omada). A running turn's
  status is sent to paired devices in English and translated where it is
  drawn (`WaitingTrailing`).

Adding a language is an `AppLanguage`, a getter on `Phrase` and its arm in
`said`, the field in each enum, and its code in `CFBundleLocalizations` in
both Apple `Info.plist`s.
