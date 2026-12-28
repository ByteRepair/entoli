# Memory

What the settings page calls Memory is two subsystems under one category:
instructions the user writes, and auto-memory the app writes. Both reach the
model in `turnPrompt`'s second system message — the half that changes per
turn — which is why neither is in `conv.jsonl` and both are re-read on every
turn: a file or a memory edited between turns is in force from the next
message rather than the next restart. The instructions half has no off switch
— the files are read whether or not the subsystem runs, and the settings
page's Memory category is where the user meets the auto-memory half and
tunes how the files are read.

## The store

A project's memories live in `<project>/memory/` — outside the workspaces the
file tools can reach — as the append-only `memories.jsonl`; `TextSearch` scores
`search` and `recall`, and a pinned memory rides in full up to `pinnedLimit`.

See `packages/entoli_core/lib/agent/memory/store.md` — "The store in detail".
Read it when changing the store on disk or how a memory is written or scored.

## What reaches the turn

Where a store exists and the recall gate is on, the prompt carries the pinned
memories in full and the rest as an index; recall adds the turn's hits as
context rather than instructions. Extraction and consolidation write in the
background on the Memory LLM, and four memory tools search, add, update and
delete.

See `packages/entoli_core/lib/agent/memory/turn.md` — "What reaches the turn in
detail". Read it when changing what a turn's prompt carries from the store or
how a memory gets written.

## Workspace instructions

`loadInstructions` reads the user's global file and the project's into every
turn; on a desktop linked files come after the global one, a project folder
adds its root AGENTS.md, a built-in project its own note, and `@path` imports
and nested AGENTS.md files met on a read are pulled in too. A file is injected
once per conversation, and `write`/`edit` refuse a file the model has not read.

See `packages/entoli_core/lib/agent/memory/instructions.md` — "Workspace
instructions in detail". Read it when changing which instruction files reach
a turn or how they are read.

## Gating

The instruction files have no gate: they are read into every turn. What the
settings page gates is the auto-memory subsystem, resolved per turn into a
`MemorySettings` by `ChatRepository._resolveMemory`; a chat or a project can
weaken it, and sub-agents run with `MemorySettings.off`.

See `packages/entoli_core/lib/agent/memory/gating.md` — "Gating in detail". Read
it when changing which memory settings reach a turn.
