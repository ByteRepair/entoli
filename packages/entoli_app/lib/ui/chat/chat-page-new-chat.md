# The new-chat screen

The screen with nothing selected, and the rule that nothing is created to stand
behind it. Its settings page is in `chat-page-settings.md`; the body it shares
with a chat nothing has been said in yet is in `chat-page-empty-chat.md`.

**And it is only a screen.** Nothing is created to stand behind it: no chat, no
`LocalChatHost`, no `ChatData`; only the composer's draft is kept, in
`<dataDir>/state.json`.
The project is `selectedProjectProvider`'s
— or another device's copy of it picked on the screen, `NewChatSession.place` —
and the settings are `_NewChat`'s own, and `Project.startChat` spends both on a
`createChat` at the moment the first message is sent — or, for a paired
device's project, asks that device to make it (see "A paired device's project,
while it is open" in `packages/entoli_app/lib/data/sync/mirroring.md`). So a screen
nobody typed into leaves nothing, which is the property this has to have, and
it gets it by choosing *when* to create rather than by holding something unsaved
— see "Starting a chat, and naming it" for the eleven branches that bought.

What that removes is a whole class of question. There is no draft to be at one
end of `ChatPage`'s arms, so nothing has to make a chat during a build, or after
a frame, or exactly once while a remount across `navBreakpoint` rebuilt the pane
— the one-at-a-time guard on `startNew` existed for that remount alone. There is
nothing to draw while it happens, so no blank frame that reads as a page which
could not load. And **switching project no longer touches the pane**:
`selectProject` writes a provider the screen watches, so the badge redraws and
the composer keeps what is in it, where before the screen was torn down and
rebuilt around a fresh draft.

The sidebar's New chat button and the assistant gesture are `openNewChat`,
which selects nothing and closes the drawer. Every other `select(null)` —
switching project, deleting the open chat, deleting them all — lands here too,
and now means what it says rather than "and quietly make one".

**Voice mode keeps the same rule**, and there is no exception left anywhere in
the app: `startVoiceChat` opens the dock on no chat and `VoiceController` makes
one when it hears the first word, so a session nobody spoke in leaves nothing
either. It makes that chat with the new-chat screen's draft — where it goes and
the settings it is made under — whichever way voice mode was opened. What that
cost is written up in "Taking turns" — the session had to stop being keyed on
the chat to be able to exist without one.

The two places that create, then, are the two that have something to put in a
chat: `Project.startChat`, holding a message, and the voice controller, holding an
utterance. Both go through `SelectedChatId.create`, which is a method on the
notifier rather than a function beside the widgets for a plain reason — a
`Notifier` has a `Ref` and no `WidgetRef`, and the voice controller is one.

There is no exception for a paired device either: with one of its projects
picked, nothing selected is the new-chat screen for that project, its question
and starters that device's, and the first message asks the device to make the
chat.
