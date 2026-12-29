# The read-only shell in detail

The detail behind "Tools" in
`packages/entoli_core/lib/agent/tools/AGENTS.md` — `bash(readonly)`, what it
refuses and the workspace variables it reads as paths. Read it when changing
what a read-only agent may run.

## Tools

**`ReadOnlyBashTool` is `bash` for an agent that only looks**, off by default
and `explore`'s. It refuses, as the call's result and ahead of the gate, any
command with a segment `profileSegment` cannot prove non-modifying — a
redirect to a file, an install, a fetch, anything the parse cannot model — and
hands the rest to `bash`, whose gate and rules still apply. It offers no
`unsandboxed`: the sandbox confines writes, so leaving it buys a read nothing
and would only raise a banner. The refusal is the
tool's rather than the mode's because a sub-agent runs under `never`: without
it, nothing but the agent's own prompt stood between `explore` and a write.
A word led by `$ENTOLI_PROJECT_WORKSPACE` or `$ENTOLI_CHAT_WORKSPACE` reads as
a path (`plainCommand`), since the app sets both last to a workspace and a
sub-agent's commands start in the chat's, not the project's: without it, a
read-only agent could not list the project it was sent to.
