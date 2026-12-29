# Settings, and backing it all up

## How Settings is built

`packages/entoli_app/lib/ui/settings/settings-build.md` — the profile card and
`ProfilePage`, the store, scopes, resets, scoped widgets, categories, parts and
filters, where the logic lives, the context section and the welcome tour's
place, and the chat and project settings pages.

## Disabled or hidden

A row that cannot be used now is one of two things, and nothing else:

- **Disabled** — another row turns it off: the sub-gates and the Memory LLM
  under Keep memories, Compact at under auto-compact, image Quality under an
  Image LLM, a project's round rows under its Omada, the sandbox grants under
  the sandbox, the browser's rows under no browser. It is drawn greyed and
  keeps its setting, so the page does not jump and turning the switch back
  on restores what was there. A disabled switch reads off, as what it turns
  on is; a choice or a count shows what it keeps. A line on the row or the
  switch says what turns it off where the switch is not beside it. Its reset
  stays live: it is how an advanced row drawn only for its change leaves.
- **Hidden** — this platform cannot do it: a phone's sandbox, a build with no
  model server, an engine that names no voices. Settings > Terminal is the one
  place a missing security feature says so, the sandbox being one. In
  Settings a category or section says so by overriding `supported`, and
  `SupportedFilter` leaves it out.

A row is never left live while it does nothing. Disabled is `EnabledRows`
(`packages/entoli_app/lib/ui/widgets/enabled_rows.dart`) around the rows a
switch governs: the shared controls under it — the scoped widgets, the
`Resettable` switch, dropdown and slider, `ProjectDropdown`, the model picker,
`InstalledPicker`, `PromptedRow`, the thinking slider — read it and draw
themselves disabled, so a page wraps the rows rather than threading a flag. A
control put under one for the first time reads `EnabledRows.of` the same way;
`EditableRow` and `PromptField` do not yet. The advanced settings are apart
from both: hidden because the user chose not to see them.

## Advanced settings

Settings > General > Advanced Settings > Show, off by default, hides the
settings whose defaults suit almost everyone. It changes what is drawn and
nothing else: every hidden setting keeps its default, which is why each one
has a default that needs no tuning.

Which settings are advanced is the declaration's: `Setting.advancedAt`, the
levels it hides at — the app's for most, the app's and a project's for the
step limit and the round order, never a chat's, whose page is where one
conversation is tuned. The scoped widgets read it, so a row built from one
hides with no word from its page. A row that is not one setting — a block
with its notes, a page it opens, a button — is an `AdvancedRow` naming the
values it stands for. Inside an `AdvancedRow` a scoped widget leaves the
deciding to it.

What a row stands for is an `AdvancedValue`
(`packages/entoli_app/lib/app/settings/advanced.dart`): a setting, whose default
is the level holding nothing of its own; a model role, whose default is
Automatic, holding neither key, so Off counts as changed; or an action, never
changed. `AdvancedSight` turns them into whether the row is drawn and whether it
carries a reset, and `AdvancedFilter` asks a part's `advancedDrawn` whether
it is drawn.

A changed advanced setting is drawn even while hidden, so nothing changes a
turn out of sight; an `AdvancedRow` over a control with no reset of its own
carries one while anything of the row's is held. A reset
that puts it back while Advanced Settings is hidden takes the row away, with
a notice saying where it went that keeps the reset's Undo (`ResetListener`). A category can be advanced as a whole:
Terminal, whose driver the automatic setup picks, is listed while Show
is on, while the Linux picked is not the setup's, or while anything it sets
in the default project differs from its default — the sandbox and its grants,
the permission rules (`TerminalSettings.advancedDrawn`); their resets are how
they go again.

## Setting overrides

`packages/entoli_app/lib/ui/settings/settings-overrides.md` — `Default` as a
live reference, why a provider is never picked on its own, the title and
classifier models, and the environment.

The categories and their pages:

- `packages/entoli_app/lib/ui/settings/categories.md` — the settings page's
  categories, their order and groups, and each one's settings (General,
  Terminal, Voice, Triggers, Sync, LLMs, Memory and the rest), the trigger
  editor, and how the list becomes the whole page when narrow; read when
  editing a category's page, the settings list or the trigger editor.
- `packages/entoli_app/lib/ui/settings/welcome.md` — the welcome tour, the
  first-run gate and `SetupPage`'s setup plan; read when touching
  `WelcomePage`, `SetupPage`, a setup step or `CliSignInDialog`.
- `packages/entoli_app/lib/ui/settings/providers.md` — the Providers category,
  the provider picker, the providers editor and the `ProviderPage`s; read when
  editing provider settings or the editor.
- `packages/entoli_app/lib/ui/settings/skills-agents.md` — the Skills and
  Agents settings pages, their rows, editors and import/export; read when
  editing `skills_settings.dart`, `agents_settings.dart` or
  `project_prompts_page.dart`.
- `packages/entoli_app/lib/ui/settings/about.md` — the About page, the version
  and the licence registry; read when touching `about_settings.dart`.
- `packages/entoli_app/lib/ui/settings/project-folders.md` — the project
  settings page's Work folders and Project folder, and what a turn does with
  them; read when touching `work_folders.dart`, `project_folder.dart`,
  `worktree.dart` or the project settings page.

## Work folders

`packages/entoli_app/lib/ui/settings/project-folders.md` — the project settings
page's **Work folders**: what they are, how a folder is picked and refused, and
where the section is drawn.

## Project folder

`packages/entoli_app/lib/ui/settings/project-folders.md` — the project settings
page's **Project folder**, what it does to a turn, and how worktrees are made
and removed.

## The trigger editor

See "The trigger editor" in `categories.md` — `TriggerEditorPage`, its
`TriggerDraft`, the prompt editor and temporary chat's Default.

## What the app is

`packages/entoli_app/lib/ui/settings/about.md` — the About page's tiles, the
version and the build number, and the licence registry; read when touching
`about_settings.dart`, `version.json` or the licence page.

## Backing it all up

`packages/entoli_app/lib/ui/settings/backup.md` — the backup's format, what it
skips, and how a restore swaps the data directory in; read when touching
`data/backup.dart`, `backup_actions.dart`, `BackupHandoff` or the Data page.
