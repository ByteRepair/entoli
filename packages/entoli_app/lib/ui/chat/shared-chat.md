# A shared chat

Share (a chat's row menu, its settings page, and the Chat menu) makes the
chat a link: `https://share.entoli.byterepair.io/#<zip>`, the zip base64url in
the fragment, which a browser never sends to the server; or a file of the same
zip, `<title>.entoli_chat`, which has no cap. The zip is a data
directory of that one chat — the stamp, `share.json` naming it, and the chat
under the default project — so unpacking it is `AppConfig.load` over a
directory like any other, and a link from an older build is brought up by
the migration chain (`packages/entoli_core/lib/store/chat_share.dart`).

**What goes is the conversation, never the setup.** `conv.jsonl` and the
sub-agents' transcripts always go; the state goes stripped to id, title and
dates and marked imported; `meta.json`, the project, the pin and the TTL are
the sharer's and stay. The system prompt, the tools and the profile were
never in the log. Everything else is picked: the chat's attachments, its
artifacts, and its workspace files.

**The dialog** (`share_chat_dialog.dart`) is framed as the project palette is,
search over every row, arrow keys and Ctrl+Space. It has two tabs over one list,
**Link** and **File**, each a `ShareTarget`
(`packages/entoli_app/lib/app/share_targets.dart`): what its footer says, which
ticked sections it leaves out, and what Share closes the dialog with — a link
for the share sheet, or the zip for `BackupHandoff.save`, the backup's route out
(a save dialog, Android's share sheet). The ticks and what they cost are
`ShareChoices` (`packages/entoli_app/lib/app/share_choices.dart`), one for both
tabs, so switching keeps them. It opens on Link, or on File once the
conversation alone is measured too long for any link. **Chat Attachments** is
its first line, one box for every attachment, its list collapsed under an arrow;
a divider, then Artifacts by their card's title and the workspace by path. A
file `isShareIgnored` names — a secret by its name — starts unticked and says
why; a credentials or build folder is one unticked line, not walked, and ticking
it sends everything under it.

**Nothing is left out unseen.** The link is capped at `appLinkMaxLength`
(`packages/entoli_core/lib/model/link_bytes.dart`), the cap every link Entoli
makes shares, and what does not fit is shown before Share, not reported
after: the sections that would go are drawn in red, and
every tick moves it. A zip compresses each member alone, so the link's length
is the conversation's cost plus each ticked piece's, exactly — what is ticked
together is compressed together, once (`ChatShareSource.measure`, one
`compute`), and `shareFit` (`packages/entoli_core/lib/model/chat_share.dart`)
sums them. Share joins those compressed members as they are rather than
compressing again. A piece whose size alone is past what deflate could bring
under the cap is answered a bound past it, never read.
Whole sections go, the workspace first, then the artifacts, then the
attachments, since those are what the conversation shows; a conversation too
long alone disables Share on Link. Share packs exactly what is ticked and not
red. File leaves nothing out and its footer is the zip's size; it needs every
piece's real size, so switching to it measures again what Link only bounded
(`measure(exact: true)`). The
share sheet takes the link, through `shareSheetProvider`, which `main` binds
to `packages/entoli_share` (see its `lib/AGENTS.md`). Where it declines —
Linux's would be a `mailto:` — or does not open, the link is copied.

**Taking one in** is `ChatShares.import`, from a link or a `.entoli_chat`
opened with the app (`ChatFileLink`, see "Links into Entoli" in
`packages/entoli_app/lib/ui/AGENTS.md`): a new chat under a new id, in the
project on screen, its workspace and attachments with it, opened. The zip is
unpacked to a temp directory and `ChatStore.importChat` takes it in —
renamed into place where the filesystem allows, its state saved through the
store and its `resources/` locked. Only what a share packs is unpacked: a
`meta.json` in a hand-made zip would otherwise set the chat's approvals and
sandbox. Two imports
of one link are two chats. An imported chat runs nothing: `ImportedBar` stands
in for the composer, saying anything in it could be malicious — drawn, like
the setup and offline bars, as a `StandInBar`, and on a mirror with no
buttons, since the home device enables it — its messages offer no edit,
regenerate or reaction, voice mode will not open on it, and
`ChatRepository._turnSettings` refuses a turn for it, since a resume, a
paired device or a trigger reaches a turn without the composer. **Enable
Chat** (`ChatEdits.enable`) deletes the workspace files that came with it first, so no command
runs over them; **Enable and Import** keeps them. An attachment that was not
shared is drawn as its box with a stop sign, and a turn reads past it.

The viewer, where the app is not installed, is `packages/entoli_share_viewer`.
