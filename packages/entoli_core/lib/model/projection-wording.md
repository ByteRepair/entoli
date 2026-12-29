# The projection

See `projection.md` for the section index.

`replay` reads the log for the UI; `projectionOf` reads it for a provider, and
the two are what the log exists to make possible. A domain `Message` is a whole
turn and a turn is several provider responses — think, call a tool, look at the
result, think again — so it splits one assistant message back into one
`LlmMessage` per response, each followed by the `tool` messages answering its
calls. Handing a response's thinking back with a later response's tool calls is
rejected, so the split has to be right. Named `projectionOf` rather than
`project`, which everywhere else here is the directory a chat lives in.

That is what `responseId` is for. `BuiltinAgent` names each step before it runs
and emits `ResponseStart`; every part the turn writes while it is set
carries it, so the grouping is read out of the log rather than guessed from the
order parts happen to be in. A part naming no response — a result, an error —
belongs to the response before it.

`ReasoningPart.signature` is Anthropic's and exists only for it: with thinking
enabled it rejects a tool-use turn whose thinking comes back unsigned. Nothing
else reads the field, so it goes when `AnthropicClient` stops needing one. It is
`AnthropicClient` that decides when: the signature arrives while the thinking
block is still open, and it is yielded there as `LlmReasoningSignature` rather
than waiting for the completion, so the block is closed already holding it
instead of being written to the log a second time.

**Nothing else words a conversation for a model.** What the model is shown of a
user's message is not what the user typed: it carries the moment it was sent,
the one that opens a conversation is dressed as a task (upstream's instance
template), a `/skill` is expanded to its body, and a file part comes back as
the bytes it names. `BuiltinAgent` used to word the turn it was about to run
while the projection worded that same turn read back out of the log, and for a
long time the two disagreed — the log holding only what was typed. So a chat
reopened after a restart, and every regenerate, sent text that was not what had
been sent before. Nothing was visibly wrong, which is why it lasted: the model
answers either version. What it cost was the on-device KV cache, where a prefix
that differs by one line is a prefix that misses, so reopening a long chat
reprocessed the whole history — the exact wait that cache exists to remove.

**The fix was not to make the two agree.** `_openTurn` projects the message it
is about to log, so the session a turn runs against is filled by the function
that would rebuild it, and "what the model is holding" and "what a reload would
build" are one expression rather than two kept level by hand. It is why
`sendPrompt` takes a `Message` rather than a text, a date and a list of
attachments: the pieces travelling separately is what let them be assembled two
ways.

**The room's mail is worded per viewer too.** A say the user addressed to a
member is, in every other participant's session, a user-role message naming
who it was for (`addressedUserTurnText`, off `Message.addressees` — the
room's own routing record, stamped at dispatch) —
the way a peer reply names who wrote it; a model cannot be asked to read a
sigil in someone else's prose and know whose mail it is. What the addressee
reads is verbatim, and the task dress (`_firstTask`) is the message that
opened the *viewer's* work — the first own mail — which in a direct chat is
the conversation's opener, so the rule reduces there to today's bytes.
A peer reply is worded the same way off its own stamped addressees —
"addressed to you", or "addressed to @x (not to you)" — so a handoff to
someone else does not read as work for the viewer; a reply naming nobody
words as a plain reply. Only user messages are mail
for the dress: `addressedTo` is false for a reply.

**The app's own notice is not mail.** A `<system-notification>` the app logged
(`isNotice`) — a user-role one that opened a turn, or a system-role note an
opener carried — words as what the app said (`noticeTurnText`: the tagged
text with its moment): never dressed as the task, never counted as the
viewer's first mail, and read only by the participant its addressees name,
or by everyone where it names nobody. It is how a reminder written between
turns reaches the next turn without looking like the user asked for it.

**A compaction keeps the user's own recent words, and may elide old results.**
Where a marker summarizes the span before its boundary, the projection keeps
the viewer's own recent messages word for word above the summary turn
(`userTailTokens`): whole messages, newest first while they fit, worded as
they were said. The task dress belongs to the conversation's first own message
rather than to the first one the walk meets, which is what lets a message kept
above a summary word the same in a live session and in a reload. The other way
round, `ToolResultElision` drops the text of the old tool results from the
request alone — the log and the session keep every one of them.
