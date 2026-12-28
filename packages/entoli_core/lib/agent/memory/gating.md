# Gating in detail

The detail behind "Gating" in
`packages/entoli_core/lib/agent/memory/AGENTS.md` — what the settings page
gates, how a project's or a chat's setting resolves a `MemorySettings`, the
Memory LLM and what a sub-agent runs with. Read it when changing which memory
settings reach a turn.

## Gating

The instruction files have no gate: they are read into every turn, and a
built-in project that ships a note reads its note instead. What the settings
page gates is the auto-memory subsystem, and `ChatRepository._resolveMemory`
resolves a `MemorySettings` per turn from it: the value is always built — a turn
with the subsystem off still carries the imports, nested and excludes answers,
since the files it reads do not ride on the store — and it is `off` where a
built-in project or the chat's own say so. The subsystem hangs off `autoMemory`,
which is on by default and owns the store; the sub-gates — recall, extraction,
the agent tools — default on and mean nothing while it is off, which is how the
settings page draws them dead under a dead master. Which project's store answers
is the project's own question, its `memory` tristate: `off` has none, as a
chat's `memoryOff` does; `on` keeps a store of its own; `inherit`, the default,
shares the default project's, so a named project's chats share those memories
until the user says otherwise. The Memory LLM — the half of extraction that
writes — travels with its provider or not at all, and with none nothing in the
subsystem writes. It is a model role like the title's, Automatic until one is
picked.

A single chat can keep out of it too: its `meta.json` carries a `memoryOff`,
and where it is set `_turnSettings` resolves `off` for that chat alone, before
the project's and the app's answers are asked. It only ever weakens: a chat
can turn the subsystem off, but it cannot turn it on for a project that has
none, nor give it back to one that has taken it away.

Sub-agents run with `MemorySettings.off`: no memories in front of them, no
tools in their hand, no extraction behind them. A sub-agent is a worker inside
one turn, and the memories are the conversation's — what a worker learns is
the turn's to keep, not the worker's to write down.
