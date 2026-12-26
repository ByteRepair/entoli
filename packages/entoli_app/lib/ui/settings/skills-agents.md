# Skills and Agents settings

## Skills

**Skills** is the list of what the agent can
be told to do by name — the bundled ones, which ship with the app, and the
user's own, made, imported from a `.skill` file or removed with their files. The
user's skills live in their own directory beside the extracted presets, so a
bundled one is not deletable and a user's is; making, import and delete are what
change it, and they reload the library the moment they are done, the one way a
change to it lands without a restart. **New skill**, **Import skill**
and **every row** open the skill page, Import's with Import and a row's with
Edit where the skill is the project's own; see
`packages/entoli_app/lib/ui/skills/AGENTS.md`. The
page's scan validates every folder in the project's own directory, each time the
page is shown, so a skipped skill is a row of its own (`Not loaded`, a warning
mark, removable) rather than an absence with only a log line behind it, and a
loaded row with a badged folder carries the warning mark too; what is wrong is
the skill page's to say. **Export rides every row** — bundled and inherited
included, since what the library serves is what the user is reading — through
`prompt_export.dart`, which resolves the bytes the way the library does (the
page's own directory, then a bundled preset, then the default project's) and
zips a skill under its own folder, because that folder is what a `.skill` import
names a skill by. The file leaves through `BackupHandoff`, the ungated port the
backup rides, so a save dialog on the desktops and the share sheet on Android
are the same call. Beside Export each row has **Copy install link**, the entry
as an `entoli://` link (see "Links into Entoli" in
`packages/entoli_app/lib/ui/AGENTS.md`). New skill, the import and the
install-to choice are the footer, a new skill landing where an import would,
pinned under the list so they do not scroll with it. Both pages are widgets
(`skills_settings.dart`, `agents_settings.dart`) taking the level they show: the
app's page is the default project's, and `openProjectPrompts`
(`project_prompts_page.dart`) pushes either at a project's `ProjectAddress`, a
paired device's included, whose entries are shown and not changed. A project's
page reads that project's library and scans that project's directory, so an
entry it holds is editable there and everything else is a row that says where it
came from — `Inherited` from the default project, or `Bundled`. A built-in's
page is the read-only version of the same thing: no import, no remove, the
badges and the export only, since what a turn in it may have is the spec's to
say. A user project's page imports without the destination combobox — it is in
that project — and the global page's import carries one, `Global` default, where
a skill the user picks can land in any project. The skill page's Install asks
the same, so a model-drafted skill is aimed the same way. A project's agents
page is the same page with `@name` prose: add, edit and delete against the
project's directory, inherited rows badged.

## Agents

**Agents** is the list of what a
message can address by name — the bundled ones, which ship with the app and are
read-only, and the user's own, written in-app and editable or removable. The
editor's tool groups start folded under their switches (`UnfoldingSwitchTile`).
An agent is one flat `.md` file (a system prompt with `description`
frontmatter), so it is written on `AgentEditorPage` rather than imported the way
a skill's directory is; the name is the file name, and editing it on an existing
agent renames the file — the new `.md` is written before the old one is taken
away, a rename onto a name another agent holds is refused in the editor, an add
onto one asks to replace it, an agent with no system prompt is not saved, and
the only thing a rename loses is a new mention of the old name, since a mention
already written into a conversation keeps the meaning it was recorded with.
The editor's **Preferred LLM** field picks a chat model for that agent and
writes it to `metadata: preferred-llm`; the app's own agents (Athena, General
and Explore) are not offered it, and a preferred model that is unavailable
falls back to the chat's model.
**Import agent** is the one way an outside `.md` comes in: it lands under its
file's own name, with a replace-confirm where the name is taken and a refusal
for an empty body, rather than through the editor — an editor pass before the
write would be a second way to make the name and the file name diverge. Export
and Copy install link ride every row, the same `BackupHandoff` route the skills
page takes, the `.md` itself the file — the picture is the device's own
convenience and stays. Every row leads with the agent's face (`AgentPicture`) —
a person mark until one is set, a still where it is a Bot Avatar, resolved over
the library's tier walk by `agentPictureProvider`. An agent's face is chosen in
its editor, the circle at the top being the button: Upload photo (PNG only, a
non-PNG pick refused with a line saying so), a Bot Avatar from the avatar
editor, and Remove where there is one; it is held there and written with the
rest of the agent on Save. The editor shows this project's own face, so one
inherited from the default project shows on the rows but not there. Add, Import
and View Bot Avatars are the page's footer, pinned under the list. The face is
`<name>.png` or `<name>.avatar.json` beside the `.md` — writing one takes the
other away — written through `writeAgentFace`
(`data/prompts/agent_pictures.dart`, beside the readers): an edit keeps the face
the agent has, a rename moves it, an import or a replace leaves the new agent no
face of the one it replaced, and a delete takes it with the agent. The rows
re-read it because `agentPictureProvider` watches the library each write
reloads. Add, edit, delete and import reload the library the moment they are
done, the same one way — every project's
where the page is the global one (the default directory is a rung of every
project's tier walk, so an inherited agent and an inherited picture go stale
everywhere if only `promptLibraryProvider(null)` is rebuilt; skills keep the
same branch), the project's own where it is a project's page. See "Skills and
agents" in `packages/entoli_core/lib/model/AGENTS.md`.
