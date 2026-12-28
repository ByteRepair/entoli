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

- **The store** (`packages/entoli_core/lib/model/settings/`, with the notes in
  its `AGENTS.md`). `settings.json`, `project.json` and a chat's `meta.json`
  are each a document of `AppData`, addressed by origin (this device's, or a
  paired device's replica), namespace (`settings`, `projectSettings`,
  `chatMeta`), project and chat; `SettingsRepo` is its typed face. Every key is
  one `Setting` declaration in `SettingKeys` — the key, a codec, the levels it
  may be set at, and for the app's level a fallback. A value equal to its
  fallback is not written at the app's level, so a file that predates a default
  gets it; a key this build does not know is kept through a save; a key that
  once had another name was moved by `migrations.dart`, so the reader knows
  only today's. `modified` in a document is when each key last changed and
  which device wrote it (`Stamp`), for two devices' copies to be joined by; a
  file written before the device rode along reads as the time with no device.
  `AppSettings`, `ProjectSettings` and `ChatMeta` are typed views over their
  documents, a getter and a setter a key.
- **Scopes** (`packages/entoli_app/lib/app/settings/scope.dart`). `AppScope`,
  `ProjectScope` and `ChatScope` are the objects that read and write a level,
  over the repo **at the address's origin**: what this level holds (`own`),
  what it would take from above (`inherited`), and `write`. A project inherits
  the app's; what only projects and chats hold — the sandbox, the rules — a
  project other than the default inherits from the default project's, the tier
  every other project builds on. A chat's scope is a draft over the page's
  copy of its `meta.json`, saved whole by Save. **Unset is offered where a
  level above carries the key (`SettingsScope.above`: the default project's
  for a project-only key, the app's otherwise) or where the key has no fallback
  even at the app's** (`SettingsScope.offersUnset`); a control then shows the
  level's own value (`shown`) and stands where the level above does. A write
  at a paired device's origin is a `dataWrite` to its owner: an `everyDevice`
  key lands there, a `thisDevice` key of that device does not, and the refusal
  is the `StateError` the page shows. `atOrigin` swaps an address naming this
  device for the device the page is about (`pairedSettingsOriginProvider`), so
  the same sections are drawn at a peer's origin.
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
  `write` handed to the widget, through the notifier setter that does it. At
  a paired device's origin a key the device keeps to itself (`thisDevice`) is
  drawn greyed (`SettingsScope.writable`, in `EnabledRows`), and the model pickers and
  the model catalog read that device's providers and roles
  (`appSettingsAtProvider`, `deviceModelsAtProvider`, each taking an origin).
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
A paired device's project is read and written there: with the device away its
page keeps the rows the two share and reads the copy kept here
(`RemoteProjectSettingsNotifier`), or shows it read only.

A paired device's app settings are drawn by `PairedDeviceSettingsPage`
(`paired_device_settings_page.dart`), opened by `pairedDeviceSettingsRoute`
from the Settings entry on `PairedDevicePage` — a route rather than an import
because the settings pages it builds reach back to that page. It lists the
app-level categories (`pairedCategories`: General, LLMs, Images, Memory) and
draws each at the device's origin, under `_atDevice`'s
`pairedSettingsOriginProvider` override: what the device shares is changed
from here and sent to it, what it keeps to itself is greyed, and a key that
never leaves it is not drawn. A change the device is away to take says so.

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
switch governs: the shared controls under it — the scoped widgets (a row of
radios included, which a page draws over a paired device's own slot), the
`Resettable` switch, dropdown and slider, `ProjectDropdown`, the model picker,
`InstalledPicker`, `PromptedRow`, the environment rows, the thinking slider —
read it and draw themselves disabled, so a page wraps the rows rather than
threading a flag. A control put under one for the first time reads
`EnabledRows.of` the same way; `EditableRow` and `PromptField` do not yet. The
advanced settings are apart from both: hidden because the user chose not to
see them.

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
  Terminal, Voice, Triggers, Sync, LLMs, Memory and the rest), and how the list
  becomes the whole page when narrow; read when editing a category's page or
  the settings list.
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

## Work folders

A project's settings page has a **Work folders** section: the folders outside
the workspaces that every turn in the project may write to, granted before
any turn so nobody has to be there to answer for them. It is what Claude
Code gets from being opened in a folder. A chat working in a repository
elsewhere on the machine otherwise left the sandbox once a command and
waited on a banner each time, and a turn left running while the user was away
was refused outright.

It is no new store. The rows are the project's `writableDirs` in
`project.json`, the list an `add_directory` "always for this project"
answer already extends. So a folder granted on a banner shows here, one removed
here is gone from the next call (the policy is read per call), and the
sandbox, the approval gate and the file tools all read it through the policy
as they always have. The list stays in `project.json` although it holds this
machine's paths, unlike `instruction_files.json`. The field was already there,
moving it would cost a migration, and a path that reaches another machine by
backup or sync names a folder that is not there, which grants nothing (below).

A folder comes from the platform's picker (`FilePicker.folder`, in
`entoli_files`) and is never typed. It is refused, with a notice, by
`refuseFolder` in `packages/entoli_core/lib/model/work_folders.dart`, the one
test any grant takes, `add_directory`'s banner included. It refuses a path that
is not a directory, the root, the home or anything holding it, the app's own
data tree (the data directory, anything under it, or anything holding it), and
anything holding the project's workspace. A row whose folder that test now
refuses says why under its path (`FolderRefusal.row`). The commonest case is
"Missing on this device", a folder that has disappeared or arrived by sync from
another machine. The turn drops such a folder from its policy as well, so it
grants nothing and a command cannot recreate it under the grant. Rows are the
shared `EditableRow`, with no tap, since a folder is only added and removed.

The folders the sandbox grants by default — the temp folders, the caches, the
toolchains' stores, a repository's `.git` — are not rows here. They are the
app's, not the user's additions, so each is a toggle beside the Sandbox
switch (a `SandboxGrant`; see "Approvals" in
`packages/entoli_core/lib/agent/approvals.md`), on unless turned off.

It is drawn only where the paths are this device's and the sandbox is what
they open. It is not drawn for a paired device's project, whose folders a
picker here cannot name. Nor is it drawn where the picked driver's
`Confinement` does not enforce the sandbox: a Windows build whose host has no
MXC support (`Confinement.none`), phones, and a Linux guest.

## Project folder

A project's settings page has a **Project folder**: the one folder on this
machine the project's work is in, usually the user's own checkout. Where a work
folder only grants writes, this says where the work is. It is
`projectFolder` in `project.json`, picked and refused the way a work folder
is, and a project's own: the default project's is not inherited. A turn reads
it as a `ProjectFolder` (`packages/entoli_core/lib/model/project_folder.dart`),
sealed: a `RepositoryFolder` or a `PlainFolder`, or none where this machine has
no directory at that path, as with one synced or restored from another. That
one object rides on `TurnSettings`, and the grant, the prompt and the AGENTS.md
all ask it. It replaced writing "the project lives in ~/x" into the project's
AGENTS.md.

**Each place has one owner.** The folder is the user's, and changes to the
project are the result. The chat workspace is the chat's: scratch, downloads,
reports, and its worktree. The project workspace holds what outlives a chat.
The shell still starts in the chat workspace, so a relative scratch write
cannot land in the user's repository.

What it does to a turn:

- **It is granted** like a work folder, added to the policy's `writableDirs`
  rather than copied into the stored list, so clearing it takes the grant
  away. Where the folder is itself a worktree, the repository's git directory
  outside it is granted too, read from its `.git` file
  (`repositoryGitDir`).
- **It is named** in a "Project folder" section of the turn prompt, beside Work
  folders and whether or not anything is confined. For a git repository the
  agent is told to make a worktree in its chat workspace
  (`<workspace>/worktree`, branch `entoli/<first 8 of the chat id>`) and work
  there, and to work in the checkout only when the user asks. That is guidance,
  not enforcement: the checkout stays writable, since "edit it in place" is a
  request the user is free to make. A folder that is not a repository is worked
  on in place.
- **Its root AGENTS.md is read up front**, after the project's own, labelled as
  the nested walk would label it (see "Workspace instructions" in
  `packages/entoli_core/lib/agent/memory/AGENTS.md`).

**The agent makes the worktree and the app removes it.** One per chat, so two
chats running at once do not collide. Making one up front would cost every
chat a checkout, and only the agent knows what to branch from. `Worktree`
(`packages/entoli_core/lib/model/worktree.dart`) finds them from the
workspace side: a directory under it whose `.git` is a file naming an entry in
some repository's `worktrees/` is one, and that file is the only record of
which chat made it. So a path the agent chose is caught, and so is a worktree
of a folder the project has since changed or cleared. Going by the setting
would miss both.

- **On delete** (`ChatRepository.deleteChat`, which the expiry sweep and
  delete-all go through, and `deleteProject`) each is repaired and then
  force-removed before the workspace goes. Uncommitted work goes with it, with
  no warning, as in Claude Code. The branch is kept. Where git refuses, that
  worktree's own entry is deleted, a prune of one: a full `git worktree prune`
  would also take the user's own stale worktrees.
- **On a move** (`moveChat`) each is repaired where it went. Left alone, git
  takes a moved worktree for stale, and a prune or a `git gc` would drop it.

Every failure is logged and none holds up the move or the delete.

**Whether there is a folder at all is the shell driver's answer**, per
project, since a project's driver is. `Shell.projectFolders` serves the
`ProjectFolders` port (`project_folder.dart`), `none()` unless the driver
supplies one, and only the desktops' host driver does: `HostProjectFolders` in
`entoli_shell`, Windows included. A guest or a phone gets no settings row, no
grant, no prompt section, no AGENTS.md and no git run.

## The trigger editor

`TriggerEditorPage` (`trigger_settings.dart`), over a `TriggerDraft`
(`packages/entoli_app/lib/app/settings/triggers.dart`), which holds what is
edited, says why it cannot be saved (`refusal`, shown on the page with Save off)
and builds what is saved (`build`): the name, the prompt, and one row of "When"
— a segmented choice over the three sources, each kind bringing its own fields
under it: a schedule its date and time and repeat, a timer its countdown
minutes, a file watch its paths, added one at a time, and its kinds of change.
Beside them "Address to": the member the fire names, from the trigger's
project's library, or nothing for the whole room — one field for both targets,
since addressing is not a property of where the fire lands. A stored member the
library has since lost keeps its place in the list marked `(deleted)` with the
line saying a fire will reach the whole room, and is kept or exchanged rather
than silently cleared. Each kind keeps its own answers while another is showing,
so switching to Countdown and back loses nothing; a project deleted since is
saved as the default. A `trigger_set` the agent registered is shown and not
saved: the page has no Save, and the list's switch and the bar's delete are the
whole of what is editable, since the prompt is its conversation's and an edit
would be a conversation rewrite from a settings page.

**The prompt is a `PromptField`**: what the trigger will send, rendered the way
the chat will render it, over the button that opens its page, shared with an
agent's system prompt and the instructions (see "Shared UI" in
`packages/entoli_app/lib/ui/widgets/AGENTS.md`). A trigger is written once and
read many times afterwards, so the page it is read on shows the message. It is
written in `PromptEditor`, completing `/skills` and `@agents` from the trigger's
project's library, since a trigger's prompt is dispatched through it. Leaving
with something typed asks first (`TriggerDraft.edited`, under `DiscardGuard`),
in the prompt's editor and on the trigger's page under it alike.

**Temporary chat names its Default** as the chat settings page's combobox
does: the new chat a trigger makes is a chat, so Default is the project's or
the app's answer, and the pick is written onto `meta.json` as it is.

## What the app is

About is five tiles: the icon the app is wearing beside its name and version,
who made it, a link to the repository, the privacy policy, and the libraries.
It is `about_settings.dart`, beside the keyboard shortcuts.

The version is read out of the bundle rather than written into Dart, so
pubspec's number stays the only one. `tool/prepare.sh` writes `version.json`
from pubspec's `version:` and it is declared as an asset, so every platform's
bundle carries it; Flutter writes its own `version.json` for Linux, which
overrides ours there, and on every other platform ours is the only copy.
`platform.appVersion` reads it, and composing the string is shared. It is awaited into the container in `main` beside the ABI,
so nothing in the UI waits on a future for a string; where it could not be
read the line is simply not drawn, since a version nothing depends on is not
worth failing a startup over.

The build number is not reported. It comes from the build rather than from
pubspec — which deliberately carries none, since the Android version code is
derived from the three numbers and a second one to bump is a second one to
forget. CI passes `--build-number` to every build it makes, the APKs and the
AppImage alike, and it stays in the version code and the attestation rather
than on the About page.

`package_info_plus` answers the same question and was the first version of this.
It drags `win32` into the build graph of every platform, forks `stat` on Linux
for an install time nothing shows — for one field of a file this reads
directly.

The libraries are Flutter's own `showLicensePage`, not a list kept here. The
registry already holds every package that ships, and the app adds its own
AGPL (`registerAppLicence`, the entry the welcome tour shows), the bundled
media libraries' notices (FFmpeg's LGPL text and source offer among them) and
the bundled font and voice licences to it — see "How a reply is set" in
`packages/entoli_core/lib/view/chat/widgets/AGENTS.md` and "What listens and
what speaks" in `packages/entoli_voice/lib/AGENTS.md`, both of which were written against a licence page that did not
exist yet. The bundled skills join them one entry per skill that carries its
own `LICENSE.txt`, named after the skill and read from the embedded data —
`registerBundledSkillLicences` — so the notice travels with the skill wherever
the skill is redistributed, which is what a licence like skill-creator's
Apache asks. The provider marks join them as one notice
(`registerProviderMarkNotice`).

## Backing it all up

`packages/entoli_app/lib/ui/settings/backup.md` — the backup's format, what it
skips, and how a restore swaps the data directory in; read when touching
`data/backup.dart`, `backup_actions.dart`, `BackupHandoff` or the Data page.
