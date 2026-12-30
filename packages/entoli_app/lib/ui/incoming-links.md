# Links into Entoli

Entoli registers the `entoli://` scheme on every platform — Android's
`VIEW` filter on `MainActivity`, `CFBundleURLTypes` in both Apple `Info.plist`s,
`x-scheme-handler/entoli` in the Linux desktop entry, and
`HKLM\Software\Classes\entoli` in the MSI. `entoli_links` delivers them
(`incomingLinks`, over `app_links`), the launching one and every one after, on
one stream, `appLinksProvider`, that `IncomingLinks` (wrapped in `main` beside
`IncomingShares`) reads. What a link means is
`AppLink.parse` (`packages/entoli_core/lib/model/app_link.dart`), and nothing
else reads one:

- `entoli://new?prompt=…` — the new-chat screen with the prompt in its
  composer, **unsent**: a web page wrote it, so the user sends it. This is the
  form the agent harnesses take (`t3code://new?prompt=…`), so Open Bot
  Avatar's "Open in" menu can name Entoli with one entry. The prompt waits in
  `newChatPromptProvider` (`openNewChat(prompt:)`) only until the new-chat
  screen takes it, so unlike the screen's own settings it never outlives one.
- `entoli://install/marketplace/entoli/<skill|agent>/<slug>` — the
  marketplace's own preview page for that entry, its Install the same. The
  `entoli` segment names the marketplace, so another can be added without a
  new form.
- `entoli://install/<skill|agent>?def=…` — the entry carried whole, base64url:
  a skill's `.skill` zip, or an agent's PROMPT.md gzipped with `name=` beside
  it, since an agent's name is its file's and not in it. A skills or agents
  settings row's **Copy install link** makes one (`AppLink.share`, over the
  bytes Export would save), and refuses one past `appLinkMaxLength` —
  Windows' command line, about 32K characters, is the tightest hand-over —
  so a skill too big to share says so to the sharer instead. The same page
  opens with nothing fetched (`sharedEntry`), the skill page with its
  SKILL.md or the agent's page with its prompt in the README's place, since a link from anyone is untrusted text and
  the user installs only what they have seen. **A link cut short is caught
  where it is read**, because a chat app that truncates a long link hands
  over something that still looks like one: a gzip ends in its CRC and
  length and a zip in its end record, and `AppLink.parse` checks both, so a
  cut link opens the page saying it is incomplete with no Install. That is
  why an agent is always gzipped — plain text cannot say it all arrived.
- `entoli://install/avatar?def=…` — a Bot Avatar definition, raw or base64url
  JSON (Open Bot Avatar's own `def`), on `BotAvatarInstallPage`: the bot and
  Install, landing in the editor's library.
- `https://share.entoli.byterepair.io/#…` and `entoli://share?def=…` — a
  shared chat, imported as a new chat and opened. The first is the link Share
  makes, which the web viewer reads where the app is not installed; the second
  is the viewer's Open in Entoli. A cut-short one says so and imports nothing.
  The phones claim the host, so the first opens here where Entoli is
  installed: Android's verified `VIEW` filter, iOS's `applinks:` associated
  domain, both checked against the files the viewer's site serves.
  See "A shared chat" in `packages/entoli_app/lib/ui/chat/AGENTS.md`.

- `file:///….entoli_chat` and `entoli://open?path=…` — a chat exported as a file
  (see "A shared chat" in `packages/entoli_app/lib/ui/chat/AGENTS.md`), opened
  from a file manager, imported as a shared link is. Every platform registers
  the type (`chatFileTypes`): the `CFBundleDocumentTypes` and exported UTI in
  both Apple `Info.plist`s, a `MimeType=` in the Linux desktop entry with the
  AppImage's `usr/share/mime/packages/io.byterepair.entoli.xml`, two `VIEW`
  filters on Android, and the `Entoli.Chat` ProgId in the MSI. Linux and iOS
  hand `app_links` a `file://` URL, which it passes on; the rest need help.
  macOS's `app_links` passes on no file URL, so the `AppDelegate` turns one into
  `entoli://open?path=`. Windows' is a drive path, which `app_links` refuses as
  a link, so the ProgId's command wraps it as `entoli://open?path=%1`, raw,
  which `incomingLinks` reads as a string and `AppLink.uriOf` encodes. Android's
  is a `content://` URI Dart cannot read, which the files channel reads off the
  main thread, a provider being free to download it first. Reading is
  `FileHandoff.readOpened`, each platform's: iOS's deletes the copy it put in
  the app's Inbox. Android's octet-stream filter matches by name, so a provider
  whose URI carries none is not offered Entoli.

The desktops are single-instance for it: Linux's runner lets GLib emit
`command-line` (`G_APPLICATION_HANDLES_COMMAND_LINE`), here or in the running
copy, which is where `app_links` reads the link; Windows' `wWinMain` hands a
link to a running window (`SendAppLinkToInstance`) and exits.
