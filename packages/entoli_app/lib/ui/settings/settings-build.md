# How Settings is built

The profile heads the categories as a card, not a row: a figure drawn from
circles beside five lines — name, age (from the date of birth), religion and
the profession over two, held at two lines so the card's height does not move
(`profile_card.dart`, the lines from `ProfileSummary`). It opens
`ProfilePage.inSettings`, a draft only Save writes, so it reaches Settings
through `SettingsCategoryHost` (`category_host.dart`): its Save, filled in the
accent, and Reset, which asks first, go in Settings' own bar, and its unsaved
edits make Settings ask before another category, the list or leaving. Save
is off until there is an edit, and stays on the page and says so. A project's
page is the same widget pushed over the project's settings, the same two
buttons in its own bar, and Save leaves.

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
  the control its value wants: `ScopedSwitch`, `ScopedChoice`, `ScopedRadios`,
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
  device cannot do (a part's `supported`), and `AdvancedFilter`, in
  "Advanced settings" in `AGENTS.md`. A filter that hides a row can say why
  (`SettingsVerdict.notice`), and a row drawn only for its change says it when
  a change takes it away.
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
