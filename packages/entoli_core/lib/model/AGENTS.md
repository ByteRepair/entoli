# The conversation and its records

Where the notes on the model layer live. Each `## ` heading below keeps its
section name and points at the topic file beside this one that holds it.

## The conversation log

See `packages/entoli_core/lib/model/conversation-log.md` — "The conversation log", "Threads", "Merging
two logs" (whose `ChatMerge` body is in `packages/entoli_core/lib/model/sync/AGENTS.md`) and "Resending
a message". Read it when changing `conv.jsonl`, its records or its threads.
The rest of its subsections are in `packages/entoli_core/lib/model/projection.md` ("The projection",
"One accumulation", "Compaction"), `packages/entoli_core/lib/model/goals.md` ("Callbacks, and the wired
skill", "Tracked work", "Goals", "Plans") and `packages/entoli_core/lib/model/resuming.md` ("Carrying on an interrupted turn").

## Starting a chat, and naming it

See `packages/entoli_core/lib/model/starting-a-chat.md` — "Starting a chat, and naming it" and
"Suggested replies". Read it when changing chat creation, naming or reply
suggestions.

## Skills and agents

See `packages/entoli_core/lib/model/skills-and-agents.md` — "Skills and agents" and "Tools per agent".
Read it when changing the prompt library, skills, agents or their tools.

## Resending a message

See `packages/entoli_core/lib/model/conversation-log.md` — "Resending a message". Read it when changing
how a message is edited or regenerated.

## Reactions

See `packages/entoli_core/lib/model/reactions.md` — "Reactions". Read it when changing reactions and
their retraction.

## Attachments

See `packages/entoli_core/lib/model/attachments.md` — "Attachments". Read it when changing attachments,
the camera, paste or a chat's `resources/`.

## Triggers

See `packages/entoli_core/lib/model/triggers.md` — "Triggers", "The layers", "The agent's own", "Who a
fire addresses" and "What a fire says". Read it when changing triggers.

## On-disk layout

See `packages/entoli_core/lib/model/on-disk.md` — "On-disk layout". Read it when changing what the data
directory holds.

## Read-only directories

See `packages/entoli_core/lib/model/on-disk.md` — "Read-only directories". Read it when changing
`ReadOnlyDirs`.

## Migrations

See `packages/entoli_core/lib/model/on-disk.md` — "Migrations". Read it when adding a migration.

## Projects

See `packages/entoli_core/lib/model/on-disk.md` — "Projects". Read it when changing projects or the
workspaces.

## The data store

See `packages/entoli_core/lib/model/data.md` — "The store", "A node",
"`DocumentNode`", "`ChatLogNode`" and "What owns what". Read it when changing
`AppData`, a node, or where a namespace's bytes live.

## The automatic update

See `packages/entoli_core/lib/model/update.md` — "The automatic update". Read it when changing the
self-update.

## Settings

See `packages/entoli_core/lib/model/settings/AGENTS.md` — "The store", "Origins
and addresses", "The declaration", "Away" and "Merging". Read it when changing
`AppData`, `SettingsRepo`, a key's declaration in `keys.dart` or how a document
crosses to another device.

## Importing from other tools

See `packages/entoli_core/lib/model/import/` — the `ImportSource` base class
the UI drives and the kind-by-kind import it runs (`ImportKind`, `KindReport`),
what a scan, selection and report hold, `ImportRun` (the writes), the
`ConversationImporter` and `PromptImporter` collaborators, and `imports.json`
(the device-local ledger, one of `machineLocalFiles`). Each tool's on-disk
layout is in `packages/entoli_core/lib/store/import/AGENTS.md`. Read it when
changing what an import writes or how a tool's data is read.
