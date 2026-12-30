# Mentions, expansion and completions

See `skills-and-agents.md` for the section index.

**What a message named is resolved once, where it is composed; what each name
means is read off the library every time.** `ChatRepository.composeUserPrompt`
is the only place a user's message is made, and it calls `promptReferences`:
the skill and agents the text names that the library knows go into the message
as `references`, as written — `/review`, `@researcher`, sigil included, so a
skill and an agent of the same name do not collide. A name the library did not
know is not recorded, so a path stays prose on every later reading even if a
skill of that name turns up.

It is on the repository rather than in `LocalChatHost` because that is what
makes it unskippable. The host was the only sender when this landed, and a
second one — a headless entry point, a share target that sends rather than
prefills — would have compiled perfectly while quietly sending the four
characters the user typed. Composing a message is now the same kind of thing as
resolving which model answers it: something the repository does for a turn, with
nowhere else to get one.

The names alone, not what they meant. A message used to carry a copy of each
body, so a year-old turn read the words it was sent with. That was half right
for an agent, whose body nothing read back — whoever runs as it is looked up in
the library when it runs — and wrong for a skill, which is a directory of
files: a copy of `SKILL.md` alone is a part of the skill out of step with the
scripts and references beside it, which the model is told to run and read as
they are now. So `/skill` is expanded at read time, by the projection, from the
turn's library — the project's as it stood when the turn began
(`expandedPrompt`). What that costs is said here rather than discovered:
editing a skill rewords every turn begun after it — a provider's prompt cache
misses once — and a skill since deleted leaves the turn reading as the `/name`
the user typed; a turn already running keeps the library it started with.
Flipping "Made using Entoli" does the same to every turn begun after it: the
turn's `TurnSettings.madeUsingEntoli` carries the answer, and
`PromptLibrary.withAttribution` resolves a skill body's `{{#signed}}` block by
it. The co-author trailer itself is the turn prompt's rather than a skill's: a
compaction rewrites the conversation below the two system messages, so a rule
a skill carried was gone by the time the commit was written.

`mentionedAgents` reads the same list for the `@agent` half, which is why a
resumed turn is still handed to the agents its message named. Only the names:
the sub-agent runs under its file as the library has it when `task` runs. The
mentions stay in the text and are not stripped, so what the user reads and
what the model reads name the same agent.

**A mention of an agent not in the room is a delegation** (see "The room and
its participants" in `packages/entoli_core/lib/model/room/AGENTS.md`): the
participant answering is told so in the per-turn system message; the reply is
still theirs. The agent's prompt is not put under theirs: that runs its words
with none of its `tools:` limits and does the work in the conversation, when
`@` is what a user types to ask for a sub-agent. A turn with no `task` (a
headless chat, a device with no shell, an agent whose file has a `tools:`
list) is told nothing, and the mention is prose. In an Omada room every
library agent is a member, so mentions talk to members and `task` is for a
sub-agent that is not a room turn. Who is in the room, and so who a mention
promotes rather than delegates to, is the room's `Roster`.

`completions` is therefore **not** on `AgentBackend`: `completionsProvider`
is a family keyed by project, reading the project's library directly and
synchronous. The composer and the trigger editor pass the project they are in;
the repository's `composeUserPrompt` resolves the project's library through
`libraryFor`, so a message is composed against the same set the chat it lands
in will offer.
