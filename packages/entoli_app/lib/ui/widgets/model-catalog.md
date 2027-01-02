# The model catalog

See `AGENTS.md` for the shared widgets a picker is drawn with.

Every model picker is a field that opens `ModelCatalogPage`: a search over every
model the configured providers offer, with what each costs and can do, under the
entries that store less than a model — the null entry and each provider's
Default. Both take a `SettingsOrigin` (this device's by default): on a paired
device's settings page they list that device's providers and roles, and the
catalog is read-only there — no Add, no star, no Manage. Under the search is a
row of chips, one per `ModelTrait`
(`app/model_trait.dart`, the Add provider page's too) that tells the listed
models apart: one every model has, or none, filters nothing and is not drawn.
What a picker is offered is its `ModelRole`'s: the chat LLM only models
that talk (text in, text out) and call tools, since the agent works through
tools; title, classifier and memory any model that talks, being plain
completions; the image model only models that make images; the transcription and
speech models only what models.dev says transcribes or speaks, beside the
installed on-device voice models under `localProviderId` — see "A provider's
models" in `packages/entoli_voice/lib/AGENTS.md`. An endpoint's own listing is
offered to the chat roles alone, since nothing says one of its models is
anything else.

`ModelInfo` holds only the models.dev fields something reads, and the cache and
the built-in snapshot are trimmed to those. Structured output went for that
reason: nothing sends a schema, the background roles parse their JSON from text.

The models come from `ModelCatalog` (`model/model_registry.dart`), which is
models.dev's own shape: a provider is matched to its models.dev entry by its
Provider ID (`LlmProviderConfig.catalogId`), then by base URL, and the model by
its exact id inside it. Never by its name. The id (`LlmProviderConfig.id`) is a
UUID given when it is added, what the settings, the secret store and every chat
point at, so a rename moves nothing; the name is what the user calls it, unique
among the providers, so a second account at one service is a second entry under
a name of its own; the Provider ID is its models.dev key. An entry in
`settings.json` with no `name` reads its id as all three.
`ModelCatalogRefresher` (`data/model_catalog.dart`, started by `main`) loads it
— the cached copy in `<dataDir>/models.json`, then a fetch when that is a
day old — asked at launch, every half hour while the app runs, and when the
first provider is added, and by the picker's refresh button whatever its
age. With no cache there is nothing to load: the setup screen's first step,
`ModelCatalogSetup`, fetches it before the app is used, on the first launch
and on any later one whose copy has gone, since the limits, capabilities,
names and prices of every model come from it. Skipped (no network), the
Defaults are still pickable, as the preset names their ids, and are taken
to do what they were picked for; what is lost until a fetch lands is their
limits, so compaction reads the Total Context setting and a reply the
response length fallback. A launch with no copy asks again, so an offline
one is a Skip each time until the network is back. A preset's Defaults are the
preset's, not the entry's: an entry carries the ids it was added with, and
reading any origin's settings puts the current preset's over them
(`withPresetDefaults`), so a release that changes one reaches providers
connected before it.

A card's star puts its model in `AppSettings.favouriteModels`, one app-level
list of (provider, model) pairs, and the Favourites section under Quick picks
lists the starred ones the picker's role can use, in the order they were
starred — so one list serves every picker, and an image model starred there
does not turn up among the chat models. A starred model whose provider has gone
is simply not listed; the pair stays until it is unstarred, should the provider
come back.

**Every model job is answered in one order** (`ModelRoles`,
`app/settings/model_roles.dart`):

1. What the user picked, where it can do the job here; Off turns it off.
2. The provider new chats run on: its own pick for the job, or for a job a chat
   model does, new chats' model itself.
3. The other providers' own picks, as Settings lists them.
4. This device's providers' own picks: the on-device one's, then Apple's.
5. Nothing, which is off.

A provider's own pick for a job is the provider's to answer (`chatModel`,
`lightModel`, `speechModel` and the rest on `LlmProvider`), this device's
included: the on-device provider picks the catalog's first downloaded model,
then one added by link, and for a voice the system's engine last; Apple's names
its model. So a chat on this device keeps every other job on it at step 2,
with no rule of its own. The backend asks a provider the same, so a Default
entry means one thing wherever it is read. The settings as resolved name the
model each setting comes to, so a reader never works a Default out again.

"Can do the job here" is one question, `DeviceModels.serves`: the provider
runs here (set up, or this device's own) and serves the model, or for its
Default entry the one it suggests, as what the job takes (`ModelRole.offers`).
Every step asks it, a chat's own pick too, and the pickers ask the same of a
provider. So a listener a provider cannot be fed, on a platform that cuts no
utterances, is ruled out by what the provider serves rather than by a rule beside it. Whether a model is too
small for turns is the same kind of question, asked of its window: a chat, a
memory pass or a sub-agent needs one that holds the agent's prompt and tools
(`ModelInfo.holdsTurns`), a title or a verdict does not. Apple's model, whose
window is 8,192 tokens, is kept to the short asks by that and nothing else. A downloaded model's window
is the one this device plans for it, so a phone short of memory runs no chat on
it. A model nothing describes is taken to call no tools, so it runs no chat
until the user adds it by hand and says it does.

Dictation is one more job (`dictation_models.dart`), with no setting of its
own: what the user picked to listen with in voice mode stands for it, as that
provider's streaming model; with nothing picked, steps 2 to 4 find one. Where
none streams, it listens as voice mode does.

Steps 2 to 5 are **Automatic**, which is what a setting holding nothing is, and
they are worked out when the settings are read (`resolvedSettingsProvider`)
rather than written down, so adding or removing a provider takes effect at once.
`appSettingsProvider` holds what the user picked and is what a picker shows and
a save writes; anything that runs a model reads the resolved one. Off is stored
as `modelOff`.

A picker's reset goes back to Automatic, and so does a pick whose provider is
removed, whose provider no longer lists the model, or whose download is deleted.
A pick naming a model this device does not have, or a provider that is not
configured, is passed by when the settings are read (`DeviceModels.model`) and
shown as Automatic, but kept, since a system engine can be gone for one launch.
A launch probe that fails (Apple's handshake, Android's engines) says nothing
is there, for the same reason: what it names is passed by for that launch, and
Automatic is never handed something that may not run. A chat's own pick is
passed by the same way (`chatModelOf`, through `DeviceModels.serves`): its
turns run on the app default and its field reads as Default, even where that
default is a hosted provider. Whether a hosted model can do a job is
models.dev's word, so the settings are read again when its catalog lands.
"No longer lists" is read off models.dev's catalog alone, once fetched, and
only for providers that list from it: an endpoint's own list can name just
what is loaded, and a model added by hand is in the catalog's listing. A voice
model is never read that way, no endpoint listing them all.

A model the catalog does not list is added through `CustomModelPage`
(`custom_model_page.dart`) over a `CustomModelDraft` (`app/custom_model.dart`),
onto the provider it is reached through (`LlmProviderConfig.customModels`, in
the same shape), where it comes before the catalog's own entry of the same id.

A provider's own list is asked only where the user names one: the provider
page's Models endpoint (`LlmProviderConfig.modelsEndpoint`), empty by default.
The hosted providers' `/models` add nothing to models.dev's entry — ids alone,
plus retired and non-chat ones — so an empty field lists the catalog's entry, a
filled one lists the endpoint's instead, and a provider models.dev does not know
offers nothing until one is named. Listing is the provider's, and so is
saying what it knows of what it lists (`LlmProvider.describeModels`, a
`ServerModel` each, every property null where it says nothing): Ollama says
what each model can do (`/api/tags`, then `/api/show`), LM Studio the same
(`/api/v1/models`), unless another list is named, and an OpenAI listing says
only the id. A window is said only where it is set (Ollama's `num_ctx`, a
loaded LM Studio copy's), since neither says the default it runs the rest
with. The registry records what each said in the catalog
(`ModelCatalog.recordServed`), and a lookup puts it over models.dev property by
property: the provider's own entry, or for a model that entry lacks, the same
id anywhere in models.dev, the one guess across providers. Only what was said
is kept, so a newer models.dev is read at once; a provider that could not be
asked keeps what it said last, one no longer configured loses it, and the
listing is asked again when models.dev changes, not when what it said lands.
It runs at launch, so a pick of a listed model is known for what it is as soon
as its server answers.
