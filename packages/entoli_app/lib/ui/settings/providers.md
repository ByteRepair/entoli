# Providers in settings

**Providers** is the endpoints — and the keys, which are not in
`settings.json` at all: a key typed into a provider page (or the
recommended-provider card) goes to the secret store, under the provider's id,
and the row says "Connected" rather than showing any of it — "Needs a key" where
neither a stored key nor its named variable is there, "On this computer" for a
local server, and an endpoint typed in by hand carries its address in front
(`ProvidersSection`, `provider_settings.dart`, the overview, where each row also
carries its allowances), and its X asks before removing one, since the key and a
program's sign-in go with it. A row opens the providers editor on it (see "The
providers editor" below). Adding one opens `showProviderPicker`
(`provider_picker.dart`), a page of its own: every preset and every program this
platform runs, as a card under its company's `ProviderMark` (an initial, the
model catalog's too, not a logo: Anthropic's trademark terms allow its marks
only in material it approves and forbid recolouring them), with no grouping,
every card one size in a centred grid (`_CardGrid`), its tags scrolling inside
it rather than growing it. Above the cards are three rows of `ToggleChip`s: the
`ProviderTag`s (Private, Opt-in data collection, Opt-out data collection, Paid,
Free), in two groups of which one each may be picked (`TagGroup`: what is done
with the prompts, and what it costs; picking one unpicks the rest of its group),
every one picked required, so Free and Private shows nothing; the `ModelTrait`s
(`app/model_trait.dart`: Reasoning, Sees images, Makes images, Transcribes,
Speaks, Speech to speech), every one picked required of some model of the
provider's; and the companies, any one picked allowed, since an offer has one
(`ProviderFilter`, `packages/entoli_app/lib/app/settings/provider_filter.dart`).
**A provider's traits are what it serves, not what models.dev lists**
(`ModelTrait.of`): the voice ones go by the kinds its class serves a model as
and the model it suggests for each, so an audio chat model is not Speech to
speech, while Reasoning and Sees images are models.dev's word on its chat models
and so appear once that catalog has landed. A card shows its traits as tags. A
provider's tags are read off its `terms`, which also name its company (`maker`).
Private is no setting that could have it trained on; one that trains only once
the account turns it on (Anthropic's and OpenAI's APIs, OpenRouter's routing) is
Opt-in data collection; one that trains until the account turns it off or pays
(a plan's program, a free tier) is Opt-out. A model run here is Private alone.
Custom is a card only while nothing is picked, having no tags. A free tier is
agreed to in a dialog before anything else is asked. Then the providers editor
opens over the picker on the new entry ("Connect X" for a preset), and the
picker stays until that entry is saved, so backing out of a sign-in is back to
the choice. Its page is over a `ProviderEdit`
(`packages/entoli_app/lib/app/settings/provider_edit.dart`), which holds the
entry being edited and builds what is saved: an empty base URL or models.dev id
falls back to the preset's, and an empty name to the preset's name, numbered
`-02`, `-03` on where an entry already has it (`freeProviderName`, which a CLI
connected by name from the tour is given too), the name being what tells two
apart. A preset's page is written for someone who has never seen a base URL:
what a key is and a link to make one, the key field as "Access key" and focused,
and the provider's privacy policy, with the technical fields — name, API, base
URL, models, the named variable — folded under Advanced; an endpoint typed in by
hand opens on those alone. Which is which is the preset's `terms`. A typed key
is put to the provider's own `checkKey` (`checkProviderKey` over
`keyCheckProvider`) on Save: a no leaves the entry unsaved, said on the key,
with Save turned into Save anyway, and a provider that could not be asked is
saved, since no answer is not a no. The key is tri-state — typed text stores, an
empty field over a stored key keeps it, and "Remove saved key" clears it —
because an empty field alone cannot say keep from clear once the field no longer
echoes what is stored.

**The providers editor** (`providers_editor.dart`) is the workspace explorer's
layout over the providers: a `SidePanelFrame` pushed over the whole window,
since Settings is one already and a second inside its sheet would be a panel
on paper. Its sidebar is `SidePanelHeader`, Add provider in a `SidePanelBar`
under it (the preset picker, its choice opened in place), and a row per
provider, a `PaperSlip` with a ⋮ menu whose Remove asks as the overview's X
does; no allowances, which are the overview's. Beside it is the open entry's
`ProviderPage`, Save at the top right (`PageAction.text`, prominent), off
until the entry differs from what is saved (`ProviderEdit.edited`). Saving
keeps the editor on the entry. A new entry is a row of its own until it is
saved; leaving it, or leaving edits for another row or out of the editor,
asks first, and a new entry left unsaved takes its program's sign-in with it.
Narrow, the sidebar is not drawn (`SidePanelNarrow.none()`): the open entry is
the page, and back returns to the overview it was opened from, a second list
of the same providers being no use on a phone.
`editProviders` opens it on a row and `addProvider` on a new entry, telling
the picker whether it was saved; `connectProvider` is one preset's page
alone, no sidebar, for the tour, which adopts what it saves.

`ProviderPage` (`provider_page.dart`) is abstract, and `ProviderPage.of` picks
the subclass from what the edit started from, so one typed in by hand stays its
page when its API is switched: `KeyedProviderPage` (a hosted preset, the key in
plain words and the technical fields under Advanced), `LocalServerPage` on it (a
`LocalServerProvider`, nothing to type, the key under Advanced),
`CliProviderPage` (a `CliProvider`, or a saved program, which has no preset) and
`CustomProviderPage` (the API, then the HTTP or the CLI fields). The base draws
the name, Save and the key check; each subclass draws only its `fields`. The
TURN password is in the store the same way; the TURN username is not a secret
and rides in `settings.json` beside the URL.
