# Skills and agents

See `AGENTS.md` for the section index.

## Skills and agents

`PromptLibrary` is the whole of what the composer's `/` and `@` menus offer,
and it is **per project**: the default project's is the base set every other
project inherits, and a project's own entry replaces a same-named default entry
for that project alone. A preset shipped for one
project is that project's alone, the generator tagging each with the project it
belongs to and the library filtering by that tag. The library is built from two `PromptSource`s in
precedence order: the presets embedded in the binary (see "On-disk layout" in
`on-disk.md`, for why they are code rather than assets, and for the per-project
tagging), then the user's own directory under the project. A skill
the user wrote replaces the preset it shares a name with, and entries come back
sorted by name, so the menu does not reorder when a source does. One library is
built per project at startup, because the directories are read off disk and
nothing downstream should wait on it; a skill dropped into the directory by
hand therefore does not appear until a restart, though nothing would break if it
did — a message resolves against whatever the library holds when it is
composed, and keeps the answer. The routes that buy a refresh are the places
that change the library from inside the app — the skills and agents settings
pages, at the app level and from a project settings page, and a `create_skill`
install — each reloads every project's library after it writes, so the change
lands without a restart. The same settings widgets serve both levels, under a
`project` parameter: a project's page writes that project's directory, and a
built-in's is the read-only view of the set it serves.

A skill is a **directory**, not a file: a `SKILL.md` and whatever files it runs
with. Its frontmatter is held to the [Agent Skills spec](https://agentskills.io)
— a `name` of lowercase letters, digits and hyphens matching the folder's, a
`description` of at most 1024 characters, and only the spec's keys
(name, description, license, compatibility, metadata, allowed-tools) at the
top level. Entoli's own keys (`argument-hint`, `user-invocable`,
`disable-model-invocation`, `invocation`, `listing`) live under the spec's `metadata:` map, which is
its extension point for per-client settings — see below in this section for
what the flags do. `skillProblems`, in
`packages/entoli_core/lib/store/prompts/skill_validate.dart`, is the one
validator, and it runs everywhere a skill comes in: a `.skill` import refuses a
non-conformant package with the reasons, `create_skill` refuses a draft the same
way so the model can fix it in-process, the loader skips a folder that does not
conform with a log line, and `tool/gen_bundled_skills.dart` fails the build
rather than ship a preset the loader would skip. Nothing is migrated: a skill
that stops loading says so on its settings row and on the skill view page, and
the fix is to edit and reinstall it.

The folder is what a `.skill` import lands and what the base directory is, and
the spec requires it to match the frontmatter `name` — so the two diverging is
now a problem, not a normal state. Its body carries the base directory above
the template, because that is the one thing every reader needs and none can
work out. An agent is still one `.md` file: a system prompt, with nothing to
run beside it.

Beside the `.md` an agent may carry a face: a profile picture, `<name>.png`
in the same directory — a PNG, picked in the editor — or a Bot Avatar,
`<name>.avatar.json` (see
`packages/entoli_core/lib/model/bot_avatar/AGENTS.md`), one or the other,
written and removed with the agent. It is no part of the document: nothing
parses it, nothing back-ups it specially (a directory that grows a picture is
still carried by the members-are-files rule), and the model is never told of it.
The picture a project shows is read over the same tier walk the library answers
mentions with — a project's own answering over an inherited one — by
`readAgentPicture`, which answers an `AgentFace` and the `agentPictureProvider`
serves and the agents list, the editor and the Omada reply's avatar read. A
bundled agent has no picture until the user's own agent of the same name carries
one.

A skill has two halves to being reachable, and they are separate. **User
invocation** is a `/name` in the composer, offered while the skill is
`user-invocable` (the default); **model invocation** is the `skill` tool,
offered while it is not `disable-model-invocation: true`. A skill can be the
model's alone, the user's alone, or both: `user-invocable: false` drops it from
the `/` menu, and `disable-model-invocation: true` keeps it out of the tool and
of the system-prompt listing, so the model reaches it only because the user sent
it.

**How much of a skill the prompt lists** is its `SkillListing`
(`skill_listing.dart`), which words the line: `full`, `short` (the description's
first sentence), `name-only` or `hidden`. A bundled skill picks with
`metadata.listing`, `full` where it says nothing, since a model does not search
for what it cannot see was cut. The key is ignored on every other skill, the
user's and the marketplace's alike, and they get `SkillListing.installed`: each
is a cost in every prompt, so none may claim more of it. The rest of a
description is what `skill_search` answers with.

`PromptDocument` reads only the top-level scalars and the `metadata:` map —
`description` and the metadata keys are all the menu and the tool gates need.
The parsing itself is `Frontmatter`, in `frontmatter.dart`, its own file so the
build-time generators can read a skill's frontmatter without dragging the
freezed models into a checkout that has not run build_runner yet. The syntax is `_skillReference` and `_mention`, in
`prompt_library.dart`, beside the library they are read against rather than in
whichever layer happened to need them first. `activeCompletionToken` in
`CompletionField` has to agree with those two patterns: anything the menu
offers has to dispatch.

`/name args` expands to the skill's body with `$ARGUMENTS` substituted (or
appended); a name the library does not know is left alone, because it is more
likely a path. `/server:prompt args` is an MCP server's prompt instead,
fetched as the message is sent and kept on it (see "Prompts" in
`packages/entoli_core/lib/agent/mcp/AGENTS.md`). The `skill` tool hands the model the same body through the same
`withArguments`, so the two routes put the same words in front of it. `@name`
hands the work to that agent: `/` puts words in front of whoever answers,
`@` names who should do it.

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

## Tools per agent

**An agent owns what it may use.** `AgentDefinition` (`agent_definition.dart`)
is an agent built over its `.md`: its instructions and its `tools:` list, the
tool ids it is offered among the ones an agent can be granted. With no list,
each tool's own default decides, which is what lets a tool exist for the agents
that name it and stay out of every other prompt. Every turn has a file to run
as — Athena's is bundled — and `AgentDefinition.blank`, no file and every
default, is only a new agent's starting point and what a name the library
has lost resolves to. `BuiltinAgent` holds one, and it is the same object
whichever way the agent runs: the `task` runner and a member's turn each
resolve it from the library and hand it over, and the offer narrows by it —
the request's tools, the dispatch and the system prompt's tool sentences all
read the one list, so an agent's prompt names only what it has. A mention in a
direct chat runs the agent as a `task` sub-agent, so its list holds there too.

The list is one scalar, `tools: read, bash(readonly)`, because `PromptDocument`
keeps scalars; a YAML list is read the same, comma-joined, and `tools: []` is
none. `Frontmatter.listKeys` is the only place a list is read at all: a list
under any other key is still dropped, so a skill carrying one does not start
failing the spec's key check. The editor writes no key while the switches sit at the defaults, so a
default added later reaches that agent, and keeps ids this build does not know.
Writing goes through `AgentDefinition.toSource`, which writes back the
frontmatter keys and `metadata:` it does not edit — a hand-written key survives
an editor save.

**An agent may name a preferred LLM.** `metadata: preferred-llm` holds a JSON
`{"providerId", "modelId"}` pair, written by `AgentDefinition.withPreferredLlm`
and read by `preferredModelOf` in `chat_repository.dart`. A turn running as
that agent uses it where the repository's `modelHere` says the model can run a
chat here, else the chat's own model through `chatModelOf`. Its window is the
one a turn's compaction measures against, and compaction summarises on it.
Athena, General and Explore run on the chat's model and ignore the key. The
agent editor draws the picker for custom agents alone, and clears the key when
reset to the chat's model.
