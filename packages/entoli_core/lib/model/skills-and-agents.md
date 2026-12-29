# Skills and agents

See `AGENTS.md` for the section index. Invocation and mentions have their own
notes beside this one.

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
its extension point for per-client settings — see "Skill invocation and
listing" in `skills-and-agents-invocation.md` for what the flags do.
`skillProblems`, in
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
bundled agent carries its own face, embedded as `<name>.avatar.json` from beside
its `.md` (Athena, General and Explore do); a face on disk wins over it, so a
user who gives one a picture of their own sees theirs.

See `skills-and-agents-invocation.md` — "Skill invocation and listing": the two
halves of being reachable (`user-invocable`, `disable-model-invocation`),
`SkillListing` and `metadata.listing`, `PromptDocument`/`Frontmatter` and the
mention syntax, and `/name args`, `/server:prompt` and `@name`. Read it when
changing what the `/` and `@` menus offer, how a skill body is listed or
expanded, or the patterns that find a name.

See `skills-and-agents-mentions.md` — "Mentions, expansion and completions":
`promptReferences` at compose time and why composition is on the repository,
`expandedPrompt` at read time and the attribution block, `mentionedAgents`, a
mention as a delegation, and `completionsProvider`. Read it when changing how a
named skill or agent is recorded, expanded, delegated to, or completed.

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
