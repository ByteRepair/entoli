# A chat's settings pages

`NewChatSettingsPage` for a chat that does not exist yet, and a chat's own
`ChatSettingsPage`; both draw their rows through `ChatSettingsFields`.

`NewChatSettingsPage` (`chat_settings_page.dart`) is the settings of a chat
that does not exist yet: the model, the approve mode, the sandbox, the
permission rules, the memory switch and the TTL, which are values and need
nothing to hang on. It is the settings of the device the screen's place names:
a paired device's project is its app and project values, with the rows only
that device changes drawn and not changeable. Save hands
a `ChatMeta` back rather than writing a file, and the new-chat session holds
it until `createChat` spends it. Its `ChatSettingsDraft` edits a copy, so a
page backed out of leaves the screen with what it had.

**A page of its own rather than a mode of `ChatSettingsPage`** — the two
share their rows through `ChatSettingsFields` — and the session's state
rather than a provider, both for the same reason. Folded into the chat's own
page it was null checks through a page whose subject ordinarily exists; and
held in a provider the settings outlive the screen, staying armed to land on
whatever chat is created next, in whatever project.

A chat's own page adds what a chat on disk has: its id, its workspace, the
context (`ContextPage`, a card per participant with one bar of what fills
its window, and under it a warning for each large instruction
file the turn loaded) and Delete. Delete works where the chat has no
`state.json` to read, and closes the pages over it once the write has gone
through: a refused delete leaves the page up to say so, as a failed Save leaves
Save to try again. A mirrored chat's page leaves off what is its home
device's — the model, the sandbox, the permission rules — is not saved while
the device is away, and is read again when it comes back.
