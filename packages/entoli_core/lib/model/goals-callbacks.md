# Callbacks, and the wired skill

See `goals.md` for the section index.

## Callbacks, and the wired skill

A `/skill` flagged `metadata: invocation: callback` runs code instead of
expanding its body as a prompt template — the same one `/` namespace the
opencode-era offered commands under, where frontmatter decided what a send
meant, restored under the built-in backend with the key the spec's `metadata:`
map carries. What the callback does is the closed set in
`packages/entoli_core/lib/model/wired_skill.dart` (`WiredSkill`), and the
bundled `compact`, `goal` and `plan` skills are the ones that ship. The body of
a wired skill is the user's documentation, never sent to a model —
`promptReferences` does not record one and `expandedPrompt` refuses to expand
one, so the conversation never gains prose pretending the model read it.

**The check is the `shellBypassCommand` pattern**: one function read by every
place that must not route a callback message to a model. The dispatch is in
`ChatRoom.send`. A callback that starts a turn (`/compact`, a goal's set or
resume, a plan's resume) is said as any say that does not steer: at once, or
queued behind a running turn or a held floor in the order it was sent, since
one mid-turn would rewrite the session the turn is holding. One that only
writes a mark or answers does so at once. The same read covers the title
namer, the resume offer (`endsUnfinished`), the composer's dress-up, and the
Omada author stamp. A name in the enum dispatches
whether or not the library still holds the skill — the reader of a turn being
resent cannot ask what the frontmatter said when it ran — which is also the
one cost: a user's own skill shadowing a wired name is not offered as prose.

`/goal` and `/plan` are the callbacks whose turn can be a model's: setting or
resuming a goal, and resuming a plan, change the work and then start it.
`wiredRunsModel` says which, and the readers that keep a callback from a model
ask it where it matters — such a turn is resumable (`endsUnfinished`), and the
title namer names the chat from the objective. It still addresses nobody and
never steers (`isCommand`), so it goes to Athena.
