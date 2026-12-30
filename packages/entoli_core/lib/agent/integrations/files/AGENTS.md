# External Files

The detail behind "External Files" in
`packages/entoli_core/lib/agent/integrations/AGENTS.md` — the path, the
platform calls and the tools over them. Read it when changing the files
integration or one of its tools.

## External Files

`ExternalFilesIntegration` is the domain: its one field is the folders, and
it is `unset` until one is picked. The agent names a file by its folder's
name and the path inside it, `iCloud Drive/Notes/todo.md`; a path with `.`
or `..` is refused, and a folder that no longer opens is not there at all.
A platform implements the picker and four calls on a path — `opens`,
`list`, `copyOut` and `copyIn` — and throws `NothingAt` where a path names
nothing. Reading, searching and writing text are built here over those, so
both phones mean the same by each tool.

The tools: `external_files_list`, `external_files_search` (by name, a
breadth-first walk that stops after 500 folders, since a provider lists one
folder per call and may be slow), `external_files_read` (text up to 256 KB),
`external_files_write`, and `external_files_fetch` and `external_files_put`,
which copy a file between a shared folder and the turn's workspaces. Neither
phone's shell can see a picked folder, so a copy in the workspace is how
`bash` and the file tools work on one; and a copy goes only to and from the
workspaces, so nothing else on the device reaches a shared folder. Writing and
putting are gated; fetching only writes the workspace, which is the agent's
already. Read and write go through a temporary file, so a platform copies
files and never hands their bytes over its channel.

A copy goes where `realPath` says, so a link the agent made in its workspace
cannot point one elsewhere, and a fetch to a folder lands inside it.

Those tools need the turn's paths, which is what `IntegrationTurnTool` is:
the call tool's template with the turn handed to its work. Every other
integration tool is an `IntegrationCallTool`, which needs nothing of the
turn.
