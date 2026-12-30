# Setting overrides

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

The title model differs in one thing: nothing inherits from it, so it is an
app-level pair. Its `Off` is the same `modelOff` as every model field's and is
offered in its `ModelPicker`'s quick picks; nothing picked is Automatic,
resolved by the same order, and the picker's reset goes back to Automatic and
is absent while it is already there. The classifier model is the same pattern:
a separate optional pair, at the app level, used for auto mode's command
approval and by the goal reviewer, and Automatic by default.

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
