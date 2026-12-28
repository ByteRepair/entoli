# Settings, and backing it all up

## How Settings is built

The profile heads the categories as a card, not a row: a figure drawn from
circles beside five lines — name, age (from the date of birth), religion and
the profession over two, held at two lines so the card's height does not move
(`profile_card.dart`, the lines from `ProfileSummary`). It opens
`ProfilePage.inSettings`, a draft only Save writes, so it reaches Settings
through `SettingsCategoryHost` (`category_host.dart`): its Save, filled in the
accent, and Reset, which asks first, go in Settings' own bar, and its unsaved
edits make Settings ask before another category, the list or leaving. Save
is off until there is an edit, and stays on the page and says so. A project's page is the same widget pushed over
the project's settings, the same two buttons in its own bar, and Save leaves.

Every settings page is a plain widget. The layers under them:

- **The store** (`packages/entoli_core/lib/model/settings/`). `settings.json`,
  `project.json` and a chat's `meta.json` are each a `SettingsDocument`: the
  JSON as the source of truth, read and written through a `Setting` declaration
  per key in `SettingKeys` — the key, a codec, the levels it may be set at, and
  for the app's level a fallback. A value equal to its fallback is not written
  at the app's level, so a file that predates a default gets it; a key this
  build does not know is kept through a save; a key that once had another name
  was moved by `migrations.dart`, so the reader knows only today's.
  Below the app's level, `modified` in it is when each key last changed, for
  two devices' copies to be joined by.
  `AppSettings`, `ProjectSettings` and `ChatMeta` are typed views over their
  documents, a getter and a setter a key.
- **Scopes** (`packages/entoli_app/lib/app/settings/scope.dart`). `AppScope`,
  `ProjectScope` and `ChatScope` are the objects that read and write a level:
  what this level holds (`own`), what it would take from above (`inherited`),
  and `write`. A project inherits the app's; what only projects and chats hold —
  the sandbox, the rules — a project other than the default inherits from the
  default project's, the tier every other project builds on. A chat's scope is a
  draft over the page's copy of its `meta.json`, saved whole by Save. **Unset is
  offered where a level above carries the key (`SettingsScope.above`: the
  default project's for a project-only key, the app's otherwise) or where the
  key has no fallback even at the app's** (`SettingsScope.offersUnset`); a
  control then shows the level's own value (`shown`) and stands where the level
  above does.
- **A reset wherever it would change something** (`offersReset`). Below the top
  level for a key — a project, a chat — a held value has a reset whatever it is,
  since holding one stops following the level above. At the top — the app's
  level, or the default project's for a key only projects hold — only a value
  other than the default has one: a value equal to it changes nothing a reset
  could undo, and it neither lists Terminal nor draws an advanced row. A reset
  is a `Reset` (`packages/entoli_app/lib/ui/widgets/reset.dart`): what it puts
  back (`TheDefault`, `TheLevelAbove`, which says whose setting is followed, or
  a `NamedTarget`), the write, and the write that undoes it. Its tooltip names
  the value restored, and once run a notice says what it went back to with an
  Undo. A scoped widget gets one from its scope (`ScopedReset.resetOf`);
  anything else builds its own. One widget per shape draws it, in
  `packages/entoli_app/lib/ui/widgets/resettable_field.dart`: `ResettableSwitch`
  (the reset before the switch, apart from it, a tap elsewhere on the row
  flipping it), `ResettableDropdown` (the default tagged in its menu at the top
  level) and `ResettableSlider`, with `ResettableField` beside any other
  control. A row over a setting is a scoped widget below rather than a
  `SwitchListTile` of its page's, so the rule is said once.
- **Scoped widgets** (`scoped.dart`). One setting at one level, drawn as
  the control its value wants: `ScopedSwitch`, `ScopedChoice`,
  `ScopedLevels`, `ScopedCount`, `ScopedModel` and `ScopedEnvironment`,
  each over the one resettable widget of its shape. Each
  reads its level through `scopeOf` — `scopeAt` over the widget's ref
  (`WidgetReader`, `packages/entoli_core/lib/transcript/reader.dart`), so it rebuilds
  as the documents change — and writes back through it. What a change sets off
  beyond the key — a restart to say, a re-anchor of every chat's TTL — is a
  `write` handed to the widget, through the notifier setter that does it.
- **Categories** (`settings_category.dart`, `settings_pages.dart`).
  `SettingsCategory` is the list: its order, label, icon and the group a
  `dividerAbove` starts. `settingsPageOf` gives a category's page, one file
  each (`general_settings.dart`, `llm_settings.dart`, and so on).
- **Parts** (`packages/entoli_app/lib/app/settings/settings_part.dart`,
  `settings_part_page.dart`). Settings is a tree: a category's page
  (`SettingsCategoryPage`) holds its sections (`SettingsSection`), and a
  section's rows are the scoped widgets and `AdvancedRow`s. Each is a
  `SettingsPart`, drawn only where every `SettingsFilter` lets it through. A
  page and its sections are judged before anything is built, so a section
  this device cannot run is never built, and a category none of whose
  sections passes is not listed (`SettingsCategory.offered`). A section
  made of rows (`SettingsSection.ofRows`) lists them, each a
  `SettingsRowWidget` that names what it sets (`OneSettingRow` for the
  usual one setting), and is drawn while one of
  them is: a section of advanced rows goes with the last of them, its
  divider with it, all decided before it is built. A row under a finger
  stays, and its section with it, until let go (`heldRowsProvider`). Any
  other section is one widget, drawn where it passes, its rows judging
  themselves as they build. Adding a setting is adding a row to a section;
  adding a section is adding it to its page's `sections`.
  The filters are `settingsFiltersProvider`: `SupportedFilter`, what the
  device cannot do (a part's `supported`), and `AdvancedFilter`, below. A
  filter that hides a row can say why (`SettingsVerdict.notice`), and a row
  drawn only for its change says it when a change takes it away.
- **The logic** is in `packages/entoli_app/lib/app/`, so the widgets only draw:
  a provider page's `ProviderEdit`, the trigger editor's `TriggerDraft`, the
  permission rules, CLI sign-in, on-device downloads and pairing under
  `packages/entoli_app/lib/app/settings/`; the backup's two directions
  (`backup_actions.dart`), the browser pick (`browser_settings.dart`), a model described by hand
  (`custom_model.dart`, drawn by `CustomModelPage`), and the file work behind
  the Agents and Skills pages (`packages/entoli_app/lib/app/prompts/`).

The default and title model pickers are functions (`newChatModelField`,
`titleModelField` in `llm_settings.dart`), which the welcome tour draws too.

The context's own settings are a section of their own on the LLMs page
(`llms.compaction`): Total Context, Auto-compact with its share, the budget of
the user's own recent messages a summary keeps, and whether old tool results
are elided and how many are kept. Maximum response length is not one of them
and stays under Turns.

The welcome tour is not settings: it is a widget page (`WelcomePage`,
`welcome_page.dart`), and Settings' Welcome opens it by `welcomeRoute`.

The chat and project settings pages are widgets too: `ChatSettingsPage` and
`NewChatSettingsPage`
(`packages/entoli_app/lib/ui/chat/chat_settings_page.dart`) and
`ProjectSettingsPage`
(`packages/entoli_app/lib/ui/sidebar/project_settings_page.dart`). Their rows
are the same `scoped.dart` widgets at the page's level, and where a row is a
setting another page draws too — Running commands (`ApproveModeChoice`), the
sandbox (`SandboxSettings`), the permission rules — it is that page's widget
given the level, so the rules and the words are said once. A chat's level is a
`ChatAddress`: its draft's `meta.json` (`ChatSettingsDraft` in
`packages/entoli_app/lib/app/chat_settings_draft.dart`), written as the page
changes it and saved whole by Save. What a project's page does beyond its
settings is `Project`'s (`packages/entoli_app/lib/app/devices/project.dart`),
counting and deleting it on whichever device, and `ProjectEdits`'
(`packages/entoli_app/lib/app/project_edits.dart`), its work folders. A choice
shows where it stands unset — the thinking slider at the level above's answer.
While a paired device is away,
its project's rows are drawn and do nothing.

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
Terminal, whose driver the automatic setup picks, is listed only while Show
is on or the default project holds a sandbox key other than its default, or
a rule (`TerminalSettings.advancedDrawn`); the key's reset is how it goes again.

## Setting overrides

A chat's `meta.json` overrides the app default in `settings.json`. Each level
stores `null` to mean "inherit", shown in the UI as the `Default` option —
always first in its list, with a reset beside the field while it holds one.

**A provider is never picked on its own.** Every field here is one list of every
configured model, and the model brings the provider that offers it. There was a
provider field above each of them once, and all it did was narrow the list
below: picking one pinned half a pair, so a level could inherit a model from
above while overriding the provider under it, and the model list had to answer
what to show while the provider still said `Default`. Nothing wanted either.

`Default` is a live reference, not a snapshot: a chat that pins nothing uses
whatever the global default currently is, and retargeting the global retargets
every such chat. `ModelPicker` names what it resolves to under the field.

The title model differs in one thing: nothing inherits from it, so it is a pair
or it is off, and its `ModelPicker` leads the same list with `Off` and has
nothing to reset to. The classifier model is the same pattern: a separate
optional pair, used only by auto mode, and off by default.

`settings.json`'s `environment` is what every command runs under, and where a
provider that names its key rather than holding it looks. It is read off disk
when used rather than captured at startup, so an edit applies to the next
command — and drops what commands before it exported (`.entoli-shell/env`),
since a command already running keeps what it started with. Settings wins over the process's
own environment, but a key already exported is found without having to be
pasted in. A project carries the same list of its own in `project.json`,
edited from its settings page, and a name set there wins over one set in
`settings.json`. A file with the former `opencodeEnv` key had it moved under
the new name by 8.4.0's migration.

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
