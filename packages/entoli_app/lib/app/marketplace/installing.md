# Marketplace install notes

See `AGENTS.md` for the marketplace page and where the other notes are. The
installs every route shares are `install.dart` beside this file.

## Installing

Both kinds land through the intake the app already has, and no second copy of
it was written.

**A skill is its `.skill`** — the site zips the whole directory
(`data/skills/<slug>/` including `references/` and `scripts/`) into
`_site/skills/<slug>.skill` at build time, one file per skill, served beside
the entry's directories. The preview's load parses those bytes with
`parseSkillPackage`, and installing the package goes through
`PromptInstall.skill` → `SkillFiles.install` → `installSkillPackage` — the
same path a picked `.skill` file and a model-drafted one take — in one
`ReadOnlyDir.write` over `promptsDir(skill, project)`, replace-confirm first
where the name is taken, the library reloaded after
(`promptChangesProvider.reload`: `reloadAllPromptLibraries` for the default
project, the project's library otherwise), snack last. The parser strips the
shallowest `SKILL.md`'s prefix, so the zip's top-level folder is not
load-bearing.

**An agent is the agents settings page's import shape**, aimed at the site's
files rather than a picked one (a remote one's raw files at its record, where a
listing not naming the file answers it without a request): UTF-8 decode and
`PromptDocument.parse` at preview load, an empty body refused by
`EntryPreview.installable` where the button would be, `isFolderName` on the file
name the entry carries — `installName`, the slug for a local entry, an ext
key's last segment for a remote one, whose remote directory is what the
marketplace names an agent by — through `PromptInstall.agentRefusal`;
replace-confirm, then one `ReadOnlyDir.write` block (`AgentFiles.write`, through
`PromptInstall.agent`) writing `agentFilePath` and the face through
`writeAgentFace` — the entry's picture where it serves one, none where it does
not, so an agent installed over another does not keep the face of the one it
replaced. The library reload after it (`promptChangesProvider.reload`) is what
refreshes the face: `agentPictureProvider` watches the project's library.

The destination is beside Install, `Global` default, shown only where there is
something to install: `InstallRow`, the one row an agent's page and the skill
page both draw. `PromptInstall` is the install every route shares — a
marketplace entry, a shared link's, an imported or drafted skill — so each
offers the same list, asks the same replace question and lands the same way;
`runInstall` asks the replace question first and says what landed once the page
is gone.
