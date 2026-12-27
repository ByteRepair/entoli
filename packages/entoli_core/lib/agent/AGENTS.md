# The agent loop

See `packages/entoli_core/lib/agent/loop.md` — "The agent loop in detail". Read
it when changing the loop, how a reply ends or how a turn is stopped.

## Approvals

See `packages/entoli_core/lib/agent/approvals.md` — "Approvals in detail". Read
it when changing the gate, the classifier or the sandbox.

## Running a command yourself

See `packages/entoli_core/lib/agent/loop.md` — "Running a command yourself". Read
it when changing the `!` bypass or stopping a turn.

## Hearing what was left running

See `packages/entoli_core/lib/agent/subagents.md` — "Hearing what was left
running". Read it when changing how a report is kept or wakes a turn.

## Sub-agents (the `task` and `send_message` tools)

See `packages/entoli_core/lib/agent/subagents.md` — "Sub-agents (the `task` and
`send_message` tools)", "Their own transcripts", "Following one while it runs"
and "Carrying one on". Read it when changing a sub-agent or `Delegation`.

## Sub-sessions (the `start_session` tool)

See `packages/entoli_core/lib/agent/subagents.md` — "Sub-sessions (the
`start_session` tool)". Read it when changing sub-sessions.

## Untrusted text

A web page, a search's results, what the browser shows and what an integration
reads can be written by anyone, and so can carry a prompt injection. Such a
result has `ToolResult.untrusted` set, a fact like the rest of it, and the
projection words its output between `<untrusted-text>` tags, which the system
prompt (`untrusted-text.md`) says to take no instructions from. The same tag
inside the text is defused (`untrustedText`), or a page could close it and go on
as the app. So what the app itself has to say of a result goes in its `notes`,
outside the tags: the browser hint, what the user did in the browser, a
human-verification check. Not marked: what a command prints, `curl` included,
and a file once it is in the workspace.

## Compaction

See `packages/entoli_core/lib/agent/compaction.md` — "Compaction in detail". Read
it when changing compaction: the summarizer, the budget a step is measured
against, and the compaction a turn takes of its own conversation.

## Attachments (`attachment_save`)

A chat's `resources/` is read-only to the agent (see "Read-only directories"
in `packages/entoli_core/lib/model/AGENTS.md`). The projection's note names each
attachment with its path
— `(attached, read-only: spec.pdf at <path>)` — and that path is the host's in
every shell: proot binds the chat's `resources/` at its own host path, and iSH
mounts it read-only over the data-directory bind it has at its host path
already. Both take it from `Shell.start`'s `readOnly`, which the backend builds
once per turn (`_readOnlyFor`) as the chat's `resources/` plus every prompt
directory its project reads (`promptDirsOf`, over the same tiers as the
library, My Team's included where the project runs Omada), and hands to the
agent, its sub-agents and a `!` command alike, so the guests guard the same
places. One path for every shell keeps the wording the same whichever one a turn
runs under, and needs no prefix of its own.

`read` reads under it without asking, though it is outside the workspaces.
`write` and `edit` refuse it outright rather than gate it, pointing at
`attachment_save`, which copies an attachment to `attachments/<its name>` in
the chat workspace (or `dest`) as a new file the agent can change. A tool and
not `cp` because a copy of a read-only file comes out read-only. A turn locks
its chat's `resources/` as it starts (`ChatStore.lockResources`), for chats
whose files were saved before the lock existed or arrived by restore or sync.

## Artifacts

`chats/<id>/artifacts/<artifact-id>/` holds the files the model published,
copied from its workspace when it called the `artifact` tool. The stored copy
stays as authored. The app-wide loopback server (`ArtifactServer` under
`packages/entoli_app/lib/core/platform/`) injects the base stylesheet
(`packages/entoli_core/lib/model/artifact_style.dart`) and a live-reload
script into the entry HTML when it serves it. Desktop and the phones both open
that same HTTP URL — desktop in the system browser, the phones in the in-app
web view — at `http://127.0.0.1:<port>/<project>/<chat-id>/<artifact-id>/<entry-file>`,
where the default project is the `default` segment. The loopback URL is
shareable on the same machine only while Entoli is running, not across
devices.

`FileChatStore` bumps the artifact's entry in the in-memory `ArtifactRevisions`
after `createArtifact` and `updateArtifact` finish. The injected script polls
the server's reserved `?__entoli_version=1` endpoint and calls
`location.reload()` when the revision changes, so republishing the same
`artifact_id` refreshes an open page.

A mirrored chat's artifact has no local directory: the sync hub carries it as
one zip over the ordinary resource channel (see "Attachments" in
`packages/entoli_app/lib/data/sync/mirroring.md`), `unzipRemoteArtifact` writes it
to a temp directory, and `ArtifactServer.mount` serves that directory under the
same route, bumping its revision. That staging is a port (`RemoteArtifacts`
under `core/platform/`, the hub a one-method interface), not a page: it owns
the temp directories, replacing the previous one for the same chat and
artifact only when the next checks out. A republish at the home device
announces itself on `SyncHub.artifactRepublished`; `MirroredArtifacts`
refetches a mounted copy and remounts it, bumping the revision, so an open
viewer of a mirrored artifact reloads too.
