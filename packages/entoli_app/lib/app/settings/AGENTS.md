# The settings models

See `../AGENTS.md` for the app layer's surfaces and
`packages/entoli_app/lib/ui/settings/AGENTS.md` for the pages that draw them.
The store under both is in `packages/entoli_core/lib/model/settings/AGENTS.md`.

## Scopes over the store

`scope.dart` is the app's side of a settings level. A `ScopeAddress` carries
the device whose settings they are — `AppAddress`, `ProjectAddress` and
`ChatAddress`, each with an `origin` — and `scopeAt` builds an
`AppScope`, `ProjectScope` or `ChatScope` over `SettingsRepo` at that origin.
`own` and `resolve` read the level's own document — through `SettingsRepo` at
the app and project levels, from the draft document at the chat's — gated by
`SettingsRepo.answerAt`, so the declaration's `away` policy answers when the
origin's device is not connected;
`above` and `inherited` are the level above and its answer, asked of
`SettingsRepo` so a page and a turn inherit by one chain (a project other than
the default inherits the default project's for a key only projects and chats
hold);
`shown`, `offersUnset` and `offersReset` are what the controls stand on, and
`writable(setting)` says whether this device may change the key at all: a
paired device's `thisDevice` slot is drawn and refused. `write`/`writeAll`
write at the origin, so an `everyDevice` key set on a paired device's page is
a `dataWrite` sent to its owner, and a refusal comes back as a
`RemoteWriteFailed`, naming the device by name and id, which the page shows. A `ChatScope` is a draft over the page's copy of
the chat's settings document, written as the page changes it and saved whole by
Save; a chat not made yet has no `chat` id, and its Save hands the meta back to
the chat being made.

`originAt(reader, at)` swaps an address that names this device for the device
the page being built is about (`pairedSettingsOriginProvider`, which
`_atDevice` in `packages/entoli_app/lib/ui/settings/paired_device_settings_page.dart`
provides). The same pages and sections then draw at that device's origin
unchanged. `_watch` follows this device's notifiers for a local origin and
`documentChangedProvider` for a peer's.

## Parts and filters

`settings_part.dart` is what Settings is a tree of. A `SettingsPart` (a
category, a section, a row) has an `id`, its `parts`, and two judgements read
through a `SettingReader` — `supported` (whether this device can do it) and
`advancedDrawn` (whether it is drawn as Advanced Settings stands) — which
`settingsFiltersProvider` (`SupportedFilter`, `AdvancedFilter`) turns into a
`SettingsVerdict`. `SettingsRowPart` adds `values` (an `AdvancedValue` each: a
setting, a model role or an action), `at` (the address the row is for) and
`sight`. On a paired device's page a row is not drawn where every key it
carries is `sync: false` (`SettingsRowPart.supported`): nothing there could be
shown or changed.

The rest of this directory is the logic a page calls: `advanced.dart` (what a
row stands for and whether it is changed), `model_roles.dart` (a role resolved
to a model and provider), `mcp_servers.dart`/`mcp_server_draft.dart`,
`provider_edit.dart`/`provider_filter.dart`/`cli_account.dart`,
`permission_rules.dart`, `triggers.dart`, `pairing.dart`, `integrations.dart`,
`confinement.dart` and `on_device.dart`.
