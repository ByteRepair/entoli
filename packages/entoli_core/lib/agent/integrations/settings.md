# Settings

The detail behind "Settings" in
`packages/entoli_core/lib/agent/integrations/AGENTS.md` — what an integration
declares for the user to fill in, where the answers and secrets are kept, and
`NeedsSettings`. Read it when changing an integration's fields or their form.

## Settings

An integration that reaches an account rather than a system service declares
what the user fills in: `Integration.fields`, each an `IntegrationField` over
a `Setting` of the settings schema (`model/settings/setting.dart`), so a field
is a key and a codec like every other setting, plus the words the form asks
with. Settings > Integrations draws a pencil beside the switch of every
integration with fields, and the form is built from them: a text box for text
and numbers, hidden for a `secret` field, a list for an enum (named by
`FieldChoice.label` where the enum has one).

What was filled in is kept by `DeviceIntegrations` in `integrations.json`
under `settings`, by integration id, but a secret field, which goes to
`AppSecrets` (`integration-secrets`, keyed `<id>.<field>`) — out of backups
either way, being this device's account. It is handed to the integration as
its `settings`, secrets merged back in, before anything is asked of it and
again on each save. Saving first calls `checkSettings`, which signs in, so
what does not work is said in the form and nothing is kept.

A field may also be a list of folders (`FolderListField`,
`picked_folders.dart`), which the form fills from the picker the field
carries (`PicksFolders`) rather than from typing: a row per folder, drawn in
the error colour where it no longer opens, an X that removes it, and Add
folder. A folder that stops opening — moved, deleted, its provider's app
removed — is the user's to remove and pick again; nothing repairs it. Each is
a `PickedFolder`, the name it is shown and addressed by (`Name (2)` where it
is taken) and the platform's handle, which only the platform reads.

`NeedsSettings` is the access of such an integration: `unset` until every
field it needs is filled, then granted, with no system prompt. Switching an
unset integration on, from the page or from an agent's request, opens its form
first (`switchOnWithSetup`), and a form closed unsaved leaves it off.
