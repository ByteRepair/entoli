# Skills in detail

The detail behind "Skills (the `skill` tool)" in
`packages/entoli_core/lib/agent/tools/AGENTS.md` — `skill`, `skill_search`,
changing Entoli's own settings and drafting one. Read it when changing
them.

## Skills (the `skill` tool)

`skill` is the one tool that answers from the library rather than the machine:
the model names a skill and is handed its instructions, base directory included.
It is offered wherever a model-invocable skill exists, with or without a shell,
like `ask_user` (reading text needs no machine), and is read-only and instant,
so it runs without an approval banner and carries no running label.

The result is the skill's body — the base directory over the template, the same
string a `/name` message records — with its arguments through `withArguments`,
so the model reads the same words whether the user sent it or the model loaded
it. A name the library does not know is refused with the list of what is
available, which turns a refusal into a correction.

The refusal for a `disable-model-invocation` skill is deliberate wording rather
than a plain no. The skill is available, just not to the model, and one told
only "no" will try its workflow by other means — so the answer says not to work
around it. The tool is not even offered where every skill is user-only, which
is the same fact read from the other side. A skill flagged
`invocation: callback` is refused and unlisted the same way: its body is the
user-facing note, never a procedure for the model to follow — the same reason
composition refuses to expand it.

`skill_search` finds skills by words of their names, tags and descriptions, ten
at most, each with its whole description, since the prompt lists an installed
one by its first sentence (see "Skills and agents" in
`packages/entoli_core/lib/model/AGENTS.md`). It is a tool of its own so that a
`skill` call always means a load, which is what opens a `ToolScope`. There is no
search over tools: a hidden tool is behind a skill, so finding the skill finds
it. It is always offered, and goes with `skill` in an agent's `tools:` rather
than being granted apart, so a list from before it has both. `TextSearch` does
the matching, the memory store's too (see "The store" in `packages/entoli_core/lib/agent/memory/AGENTS.md`), a word in a
skill's name counting for more than one in its tags, and that for more than one
in its description.

The system prompt lists the model-invocable skills under a Skills section, and
an empty list produces nothing at all: a device with no skills keeps the prompt
and the warmed prefix over it exactly as it was, which is why the section is
absent rather than empty.

### Changing Entoli's own settings (`entoli-customization`)

`set_profile` and `set_tone` write the app-wide profile and reply tone through
the settings notifier (`SettingsEditor`, late-bound in `main` like the trigger
registry), so the Profile page sees the change. They are `CustomizationScope`'s
(see "Tools" in `packages/entoli_core/lib/agent/tools/AGENTS.md`), as is `integration_enable`. A sub-agent has no editor, so never.
`mcp_add`, `mcp_list` and `mcp_delete` are the same shape under
`mcp-customization`, through `McpServerEditor`; see "The agent adding one"
in `packages/entoli_core/lib/agent/mcp/AGENTS.md`.

### Drafting one (the `create_skill` tool)

`create_skill` is `skill` run backwards: the model drafts a skill and offers it
for install rather than loading one. It writes the skill as a directory in the
workspace — a `SKILL.md` plus its `scripts/`, `references/`, and `assets/` —
then calls the tool with that directory's path. The backend's `packageSkill`
callback reads the directory, zips it into a `.skill`, stages it under the chat
(`skill-installs/<installId>/`, deleted with the chat, the way an artifact is),
and the tool emits a `SkillInstallEvent`. The chat draws a card; the user taps
it to review the skill and press Install, which lands it in the user's own
`skills/` directory — shadowing a bundled skill of the same name, never
replacing it, since the bundled half is code. The model cannot install it
itself: it is offered on a top-level turn (the backend hands the agent the
packager), and dropped for a sub-agent (no callback, so the tool is not on the
list), the same `one value decides what the prompt names and what the tool list
carries` rule. The install and the settings page's import and delete write
through `ReadOnlyDir.write`, because the skills directories are read-only — see
"On-disk layout" in `packages/entoli_core/lib/model/AGENTS.md`.
