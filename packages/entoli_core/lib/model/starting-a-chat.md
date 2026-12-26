# Starting a chat, and naming it

See `AGENTS.md` for the section index.

## Starting a chat, and naming it

`createChat` writes the chat — `state.json`, the `meta.json` it was handed, and
the directories under them — and returns it. **What keeps an unused chat off
the disk is that nothing calls it until there is something to say**: the screen
with nothing selected is a screen rather than a chat, and it creates one as the
first message is sent. See "Nothing selected is a new chat" for that end of it.

It used to be the other way round. The repository held one *draft* — a chat
made but not written, with whatever `meta.json` would have said held beside it —
and the first `saveState` promoted it. That bought exactly one thing, an
untouched chat leaving nothing behind, and charged for it in every method that
could be handed a chat id: `openChat`, `saveState`, `retitle`, `loadMeta`,
`saveMeta`, `loadState`, `readRecords` and `projectOf` each branched on whether
this was the draft, `deleteProject` had to forget it, and `createHeadlessChat`
existed as a second creation path whose whole job was not to touch the one draft
slot — two reminders firing together would otherwise overwrite each other's.
Deciding *when* to create instead of *whether* to write buys the same thing and
costs none of that.

`retitle` reports a `StateChanged` like any other write and `createChat` does
too, so `ChatList` and the sidebar's `SidebarData` see a new chat or a name
without a caller telling them. `Appended` is not reported to the lists: refreshing
them on every message would re-read every chat off disk to draw the same list.

A chat is created as "New chat" and stays that way unless a **title LLM** is
configured. When one is, `ChatRepository` sends the first message to it through
`AgentBackend.ask` — one call, no tools, no session, not the agent — and
`cleanTitle` cuts the answer down to a title. Nothing waits on it: it is asked
while the turn runs, and it lands through `retitle`, which writes `state.json`
alone because the turn is still adding to `conv.jsonl`. A model that cannot
answer names nothing and the chat keeps the name it has; there is no turn to
report that on.

**`retitle` takes a chat id, not a `ChatState`.** The namer's copy of the chat
is from before the turn it is naming, and that turn's own `saveState` has since
resolved the TTL and written an anchor onto the stored one — so it goes through
`ChatStore.updateState`, which sets the title on what is on disk, with no other
save, move or delete of the chat between the read and the write. It used to write the
caller's copy back whole, which took the anchor with it: a temporary chat that
got named then had a TTL to be deleted on and no `tempTtlSince` to count from,
so no hourglass in the sidebar and no countdown in the bar, until a second turn
re-anchored it a day late. Taking an id is the fix that keeps: there is no
stale state to write.

`ChatRoom._openTurn` is the other half. `saveState` returns what it wrote
*because* it is not what went in, and the head of a turn keeps that return
rather than the copy it passed — otherwise the bar draws a chat with no anchor
for the rest of the turn, and everything the room writes from there carries the
gap.

A `!` message names nothing either, and `suggestTitle` is where that is decided
rather than in the controller that calls it — it is the same kind of rule as "no
title model is configured", and it belongs beside it. A command is not a thing
said, and asking a model to name one is a model call on the very turn the user
routed away from a model, in a chat that may have no provider at all.

`ask` is the capability, not the feature: the backend is the only route to a
provider, so a one-shot question belongs on it, while the prompt and the
clean-up are `packages/entoli_core/lib/model/chat_title.dart` and the
repository composes them.

`cleanTitle` exists because the reply names the chat verbatim. Every rule in it
is one of the prompt's instructions being ignored — a quoted title, a `Title:`
prefix, an explanation on the next line, thirty words instead of twenty.

### Suggested replies

A short ask beside naming, and two objects in `reply_suggestions.dart`.
`ReplySuggester` is the asking: built from the settings (Settings > LLMs >
Suggest replies, a role filled per provider like the title's, Off where there
is none, so no suggester), it holds every rule of when to ask (`wants`: the
thread ends in an answer, five prompts in, the last one a model answered;
a reaction is not a prompt) and the prompt, the last ten messages and at
most `suggestCount` replies back as JSON. "A model answered" is
`answeredByModel`, the rule Continue reads too: not a `!` command, nor a
callback that hands nothing to a model, so `/goal <objective>` gets
suggestions and `/compact` does not, and the model is shown a goal's
objective rather than the command. The controller asks it once
a turn ends `done` and nothing runs, a queued message drained into the next
turn being something still being written.

`SuggestedReplies` is what comes back: parsed out of whatever the model
wrapped its JSON in, held to the count, and dropping a reply over `maxChars`
(80, two lines of a chip on a phone) or one starting with `!`, which a tap
would run on the user's machine. It is kept on the log as a `callEvent` of its
`eventKind` keyed by the answer's message id: a late event about a reply,
which an older build or peer keeps without reading, where a record of its own
would stop its reader at that line. So it stays under its answer on a reload
and on a mirror, and `SuggestedReplies.of` reads it back.

The bubble draws it as `ReplyChip`s under the answer
(`MessageActions.suggested`), grown in so a following list is pushed up. Not
Material's chip, whose label holds one line: a tap sends what the chip says,
so a long one wraps to two lines rather than being cut. `pick` says where a
tapped one goes, a `PickedReply`: on the end where the answer is the last
thing said to, else beside the prompt said after it, as an edit of that
prompt is, its files included. `MessageActions.replyWith` carries it out
with `send` or `editAndResend`, so a local chat and a mirror do the same, and
nothing new crosses the wire.
