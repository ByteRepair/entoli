# The chat page

One app bar, whichever layout it is drawn in. Narrow, the sidebar is the
shell's `SidePanelFrame` drawer, opened from the menu button in `ChatPage`'s bar
(`SidePanelButton.leadingOf`) rather than a second bar — two bars stacked was
the app's name over the chat's, saying nothing twice. **It names the chat,
always**: the title, the project, and the pin or the countdown. It followed the
scroll position at first — the mark and "Entoli" at the top of the list, the
title once past it — and that put the app's name where the chat's belongs for
every conversation short enough not to scroll, which is most of the ones being
started. The mark is still on the bar for the two places there is no chat to
name — the new-chat screen and a chat being read off disk.

**The bar grows with what it has to say.** Every line is counted, the title's
own included, and Material's 56dp toolbar is only the floor. Counting up from
the toolbar instead — on the grounds that one detail line fits inside it —
holds at the default text size and nowhere past about 1.2, since the title
scales with the line under it: an Android phone set to a large font was
clipping the countdown off a chat that had nothing else to say. Counted rather
than measured — a bar that sized itself to its text would have to lay the text
out to know its own height, and a `Scaffold`'s `appBar` has to answer that
before it is built — which makes the count a thing that can drift from what is
drawn. So it is not a second list of conditions: `_details` is the only place
they are written down and `_barHeight` counts what it returned. Every row is
then *held* to the number counted for it rather than measured against it —
`_TitleLine.height` for a detail line, `_titleHeight` for the title — so what
the bar adds for a line is what the line takes, at any text scale, and the
count cannot drift from the draw. Nothing is padded: the sum is the height.

The conversation is a column of `readableWidth`, centred. A phone gets the
whole screen and a monitor gets a line that can be read back to the start of.
The composer is inside that column rather than under it: a centred conversation
over a full-width field is a field twice the width of what it is answering.

**Nothing selected is a new chat.** There is one empty screen rather than two,
and it is `_NewChat` — what is missing is the first thing to say, and the
composer to say it in is already under it. The pane that used to stand in front
of it offered New Chat, New Voice Chat and Open Chat, and all three had become
the same thing said twice: New Chat was a button that led to a page whose only
content was somewhere to type, the voice one is the composer's own circle, and
Open Chat is the drawer the bar already opens.

## The rest of it

The rest of the page is in the notes beside this file, under the headings named
here.

- `chat-page-new-chat.md` — **And it is only a screen**: what the new-chat
  screen does not create, `openNewChat`, **Voice mode keeps the same rule**,
  the two places that create, and the paired device's exception.
- `chat-page-settings.md` — `NewChatSettingsPage`, **A page of its own**, and
  what a chat's own page adds: `ContextPage` and Delete.
- `chat-page-empty-chat.md` — `_EmptyChat`, **The row is off until it is asked
  for**, **Both rows are `ChipRow`s**, **The screen opens settled**, what the
  headline says (`emptyChatQuestionProvider`), and `insertCompletion`.
- `chat-page-badges.md` — **the paired devices' badges**, picking a project
  with `selectProject`, **The default project is nothing selected**, and the
  built-in projects' badges.
- `chat-page-devices.md` — **Where the next chat is made** and `SyncIndicator`.
- `chat-page-drawer.md` — `NavDrawer` and the back key, to **This shipped
  broken once**.
