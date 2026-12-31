# Find in the conversation

The detail behind "Find in the conversation" in `AGENTS.md` — the bar's
magnifier and Cmd/Ctrl+F, the `FindBar` in the composer's slot, what is
searched and the state a chat's find keeps. Read it when changing find.

## Find in the conversation

**Find is the titlebar's magnifier and Cmd/Ctrl+F.** It is `AppAction.findInChat`,
which is why it is in Settings > Shortcuts and in the Chat menu too, and it is
the last of the bar's actions, after the plan's, so its slot stays put whether
or not the chat has a plan. The bar's own actions — chapters, the plan with its
progress, find — are one list (`_ChatTitleActions`) handed to
`PageAction.overflow`: buttons where the bar has room, else the labelled More
menu in a window narrower than `compactWidth` — three dots, the glyph the
editor's More menu draws too, so it is not the sidebar's hamburger. The
running-turn spinner stays outside either. Chat
settings stays the title strip's tap and delete stays at the bottom of chat
settings, so neither moves into the menu. It is drawn on any chat on screen, as
the command is available on any chat shown (`AppFacts.chatShown`) — an empty
chat included,
since the two answers should not disagree — and it only reads, so a mirrored,
imported or view-only chat has it as well. On a chat that already has the bar
open the command re-focuses the field and selects what is in it rather than
closing it, the way a browser's Find does; the field's first tick is read when
the bar mounts, so the first command after it is not taken for one already
served.

The bar (`FindBar`, `ui/chat/widgets/find_bar.dart`) takes the composer's slot —
same width, `Paper` and corner, in place of the composer, a question, the
imported and view-only standings and the voice dock alike. The turn's own
surface (`TurnSurface`: an approval, the waiting tray, what is running, the
browser's prompts, the task list and the work strips) stays above it, where the
composer would have had one, so a turn blocked on the user is not hidden by a
search. The bar's field and buttons are one `TextFieldTapRegion`: on a desktop
any other press in the bar would drop the field's focus and Enter and Escape
with it. The draft survives because it is the `ComposerModel`'s, not the
field's; the composer being unmounted stops its dictation. Enter and Shift+Enter
step, Escape closes, and the field soft-wraps a long query instead of taking a
newline, since Enter means Next. The counter says nothing on an empty query,
"No matches" with the steps disabled where nothing matches, and `x/y` otherwise.
A query starts on the first match at or after the top of the view
(`ConversationView.topMessageId`), wrapping to the first where none follows.

**What is searched is what a row draws**, in `findInChat`
(`packages/entoli_core/lib/transcript/find.dart`): a reply's markdown as it
reads once drawn — a soft line break as the space the renderer puts there, a
hard one as a newline, code keeping its lines (`RenderedOutline.drawn`) — the
notices, a `!` command as typed, an error worded as it is drawn (with the
`Error:` the app puts in front of it, from the `Translations` the page hands
in), and a steer as the bubble of its own it is. What a message says and which
bubble it is in comes from `MessageLayout.blocks`, the layout `MessageBubble`
draws from, and the number is the block's own (`BubbleBlock.number`),
numbered by the layout: every steer counts, empty or not, and anything the
layout places inside a reply — a compaction cut or a change to the chat's
tracked work (`insertsOf`) — opens the next bubble. The page hands in the
`ActivityCatalog` and a `SettingReader` that laying a message out needs, and
the `DrawnMarkdown` on the chat's `ChatFind`, which keeps each reply's drawn
markdown by its source under a budget of characters, evicted oldest-first, so
a keystroke lays out only what changed and switching chats drops the cache
with the session. Matching is literal, case-insensitive and left to right, and
never the markdown source — a query of `**` matches nothing. `findNeedle` and
`findOccurrences` are the whole rule, and the painter counts its boxes with
them too, so what the model picked and what is drawn cannot drift apart. Tool
and activity labels, thinking and shell output are not searched: those are
chrome over what was said, or not in a bubble at all. A reply still arriving is
drawn as raw text while its count is from before the turn, so a query that
matches only the raw markdown can be painted there before its turn ends.

**State is one `ChatFind` per chat, on `ChatSession`** (`app/chat_find.dart`),
so switching chats closes find and a chat reopened has its last query; what
find has drawn of the chat's replies lives there too, so it goes with the
session. The page
memoizes the matches against the chat object and the query, and while a turn is
writing, only against the message count and the last message's id: a reply
still arriving is searched again when it ends rather than on every token, and a
change while nothing is running — an edit, a reaction, an error landing — is
searched as soon as the chat changes. A match the reader was on is kept by
`sameAs` across that change and clamped where it is gone. The `GlobalKey` that
leads to the picked bubble's highlight is on that bubble alone, held while find
is open and dropped when it closes.

A step to an occurrence in the message already on screen does not move its row:
`revealHighlight` scrolls the occurrence itself into view, off the rect its
emphasis was painted from, stopping any move in flight, and leaves the view
alone where the occurrence already reads. Where the reader has scrolled that
row out of the list so it is no longer built, the step goes through
`revealMessage` instead, as a step to another message always does: those go for
the occurrence in one move, bending onto it once the list has built its row,
rather than stopping at the reply's top and then going on to the words. Both
stop the turn's follow, and Jump to Latest is the way back to the end.
