# The providers

The detail behind "Reaching a provider" in
`packages/entoli_core/lib/agent/llm/AGENTS.md` — the class an endpoint is read
as, its key check, the presets, the welcome tour and the marks. Read it when
changing a provider class, a preset, a key check or the tour.

## A class per provider

Providers are configured in `settings.json` under `llmProviders` — id, API
shape, base URL, an optional model list — and that config is data only. **What
differs by who runs an endpoint is a class**: `LlmProvider` (`provider.dart`)
and one subclass per provider, each holding its
preset, its terms, its image model, whether it takes PDFs, its retired models,
which client it speaks through, how a key is checked (`checkKey`) and which of
models.dev's models it offers (`models`). A wire format is a client — a
provider has one rather than being one, since half of them speak the same
protocol. `providerOf` reads a config as its class: by host, so an entry
renamed by hand keeps its server's quirks; then by models.dev id; then by wire
format alone (`OpenAiCompatibleProvider`, `AnthropicCompatibleProvider`), which
is what an endpoint typed in by hand is.

Google retires a model for new accounts while its own list and models.dev
still name it, so nothing says in advance which are gone: a Gemini 404 reads
as "retired", and `GoogleProvider.retiredModels` is kept by hand.

Mistral's preset is also how a Le Chat Pro or Team plan answers: the key made
on Mistral Vibe's page (`chat.mistral.ai/code/extensions`) draws on the plan
before pay-as-you-go, and Vibe's own browser sign-in is a token for Vibe's
OAuth client, which nothing else may use.

## Default models

**A provider answers what its Default is, not only what its preset says.** A
preset's `defaultModelId` and `defaultLightModelId` are where it starts;
`LlmProvider.defaultModels` lays the `ModelDefaults` its account answered over
them, each model apart, so an account naming only its chat model keeps the
preset's light one. What was answered is kept in `DefaultModelsStore`
(`packages/entoli_core/lib/model/default_models.dart`) by provider id — a
provider is rebuilt on every read of settings, so the answer cannot live on
it, and the readers of a default are synchronous while the answer is not.

A provider that has somewhere to ask overrides `askDefaultModels`, and
`LlmRegistry.models` asks it beside listing the models, bounded at ten seconds.
An answer is what that account gets: an empty `ModelDefaults` is an account
with none of its own — a free allowance, a plan that marks no default — which
leaves the preset's, and null is one that could not be asked, which keeps what
it answered last time. Each provider bounds its own ask under the registry's
ten seconds, so a program too cold to answer in time leaves the provider its
`knownModels` rather than nothing.

Codex CLI reads `model/list`, whose `isDefault` is the plan's; Ollama Cloud
reads `/api/balance`, whose allowance says a paid plan is there — the API
names no plan, so the bands are the published prices; an ACP agent reads
`session/new`, whose current model is what the plan starts on. A plan that
lists its models and leaves out the preset's light one answers its current
model for light too (`CliProvider.planDefaults`): a light model the plan
refuses fails every short ask. Claude CLI asks
nothing: its `default` model alias is the CLI's own answer, and the CLI
resolves the plan's model itself, as Copilot's `auto` does where `session/new`
names no model. Everything else keeps its preset's, since no provider names a
key's tier over the API: OpenAI's, Anthropic's and Google's model access is not
what their rate limits or headers report.

## Checking a key

`checkKey` is a yes or no only where the provider said so: success, a spent
balance or a rate limit is a key it accepted, a 401 or 403 (Google's 400) one it
did not, and anything else throws rather than guess. Most ask the model list,
which they keep behind the key; OpenRouter's is public, so it asks `/key`, and
Z.ai and Ollama Cloud are not known to keep one, so they ask for a one-token
reply from the light default.

## Presets and the welcome tour

`llmProviderPresets` is the list of preset instances, so adding one is a key
rather than a URL nobody remembers. It and `providerOf`'s lookups are built
from one list of classes, `_kinds`, so a new provider is its class and one
entry there. A provider nothing guards — a local server, the on-device ones —
takes `KeyFree`, whose `needsKey` is what the dialog and the provider list
read.

The welcome tour offers a few of them by the service's name rather than the
API's — ChatGPT is Codex CLI, Claude is Claude CLI — to someone who knows
what they pay for and not what answers for it; no API key is asked for there,
the APIs being Advanced's. A class offered there takes `OfferedByName`, whose
`serviceName` and `connectHint` are its words on the tour, and
`welcomeProviders` is which of them and in what order; one its `supported` says
this build cannot reach (a CLI where there is no guest) is not drawn. Connecting
one is its preset's ordinary provider page, alone, adopted (`upsertProvider`'s
`adopt`): it answers new chats at the preset's default, whatever was picked
before, and the settings on Automatic follow it, so nothing on the tour asks for
a model.

`providerOf`, the presets and the tour's list are the app's
(`packages/entoli_app/lib/data/builtin/llm/providers/presets.dart`), beside the
CLI providers in `packages/entoli_app/lib/data/builtin/llm/AGENTS.md`.

## Marks

**Each provider wears its mark**: `LlmProvider.logo` answers a `ProviderLogo`
(`packages/entoli_core/lib/model/provider_logo.dart`), which the tour's model
rows and the import cards draw with `ProviderLogoMark`
(`packages/entoli_core/lib/view/widgets/provider_logo.dart`). A provider
naming no mark — an endpoint typed in by hand — gets `ProviderLogo.generic`,
the cloud the fallback wears.
