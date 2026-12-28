# LLMs, Memory and Data

## LLMs

**LLMs** is what a new chat is answered by and what names it, and how long that
model thinks — `ReasoningEffort`, sent only to a model the catalog says reasons,
since another may refuse the field; a chat's settings, and the new-chat
screen's, can override it in `meta.json`, a reset beside it putting the chat
back on the app's. Under it the **Agent** — command approval mode and the
classifier model, which travel together because auto mode is unusable without
one, and the standing permission rules the agent consults before any of it — a
**Turns** section — how a turn runs and is bounded: the retry rounds, the step
limit, and the Maximum response length, a number that is a fallback for models
of unknown limit or, switched on, a cap on every reply (see "How long a reply
may be" in `packages/entoli_core/lib/agent/llm/AGENTS.md`) — and a
**Compaction** section: the Total Context window, the Auto-compact switch and
share, how many tokens of the user's own recent messages a summary keeps word
for word above itself, and the switch that elides older tool results on the way
to the model with how many newest ones stay whole. The Agent was under General
until it moved beside the model it runs. How long the model thinks and the
image model's Quality are both a `ThinkingSlider` (see
`packages/entoli_app/lib/ui/widgets/AGENTS.md`).

## Memory

**Memory** is what one conversation leaves the others: the two `AGENTS.md`
files every turn is read from — the user's own at the root of the data
directory and the project's in its workspace — and the ways a turn may keep
what they pull in out: imports and the nested ones found on a read, both on by
default, and the patterns that keep a file out; the built-in projects read a
note the app ships instead of any file. Beside them the memories the app writes
for itself, which the recall, extraction and tools sub-gates and the Memory LLM
steer; the profile pages edit the files — the global page the user's own, the
project page the project's, and no built-in project's — and the memories
themselves are looked at on a page the settings draw. The two halves are
"Memory" in `packages/entoli_core/lib/agent/memory/AGENTS.md`.

## Data

**Data** is all of it at once, out as one file and back — see "Backing it all
up" in `AGENTS.md` — and, on a desktop only, **Import from other tools**
(`import_page.dart`), which opens the shared `ImportPage` over the tool cards
the `ImportController`'s sources give it: it scans every source as it opens,
the review follows the ticked cards, and then the report (see
`packages/entoli_core/lib/model/import/`). A card wears what the scan found for
its source — `3 chats · 1 project` — and the review below is one group per
source, its kinds numbered — `3 chats` —, its projects and whether they take
the source folder as their project folder, so what to import is picked per
source and nothing is said twice. Once it has run the report stands alone: the
heading and the cards go. What a source could not read is a line under its
heading there, and what failed to import a line in the report: both are
`ErrorMessageText` — the chat's error red — in a `SelectionArea`, so the text
can be copied out, and there is no log beside them.
