# The app's languages

The interface is in the language of Settings > General > App Language, which
is the system's unless one is picked. `AppLanguage` lists them; a
`Translation` is the interface's words in one.

**The English in the source is the key.** `context.tr("Delete all chats")`
looks the phrase up in the language's catalogues, and one with no translation
shows in English. So the code reads as what it shows, and rewording English
is an edit to the catalogues too: `test/core/translation_test.dart` fails on
a `tr` phrase the Greek lacks, and on a Greek phrase whose placeholders differ.

- In a widget it is `context.tr(…)` (`view/translation.dart`), which rebuilds
  when the language changes. Where there is no context it is
  `translationProvider` (`transcript/translation.dart`), as `ref.read` or an
  activity's `reader.tr`; a plain function takes a `Translation tr`.
- A value goes in by name, `tr("Delete {name}?", {"name": name})`, never by
  interpolation or by joining two phrases: another language orders them
  differently. A count is `tr.count(n, "{n} chat", "{n} chats")`.
- Two meanings of one English phrase want two phrases: the key is all that
  tells them apart.
- **A constant stays English where it is declared** — an enum's label, a menu
  item's title, a map of options — and is translated where it is drawn:
  `context.tr(theme.label)`. A shared widget draws what it is handed, so its
  caller translates.
- **Only what the user reads is translated.** Not a prompt, a tool's result or
  anything else the model reads, not a log line, not an exception's text, not
  what a user or a model wrote, not a name (Entoli, Omada).

A catalogue is in the package whose phrases it holds: the core's in `greek/`
here, the app's in `lib/app/l10n/greek/`, the viewer's in its
`translations.dart`. Adding a language is an `AppLanguage`, a catalogue in
each, and its code in `CFBundleLocalizations` in both Apple `Info.plist`s.
