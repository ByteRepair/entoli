# Skill invocation and listing

See `skills-and-agents.md` for the section index.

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
freezed models into a checkout that has not run build_runner yet. The syntax is `skillReference` and `_mention`, in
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
