# Local model notes

See `AGENTS.md` for how a local model reaches the agent.

## The engine

**What runs models is a `LocalEngine`, one per platform**, chosen by
`createLocalEngine` in `core/platform/` and nowhere else. `OnDeviceProvider`
holds one and asks it for the `client`, so the provider knows nothing of
servers or ports; the On-device page draws its `catalog`, its `running` rows
and only the `controls` it names. `NoLocalEngine` is a platform with none,
`missingFromBuild` where a platform that builds a server got a build without
one.

**Everything an engine does but load a model is written once**, in
`RuntimeEngine` and the classes it is made of, so llama.cpp and MLX differ in
one place each — their `LocalRuntime`:

- `LocalRuntime` is the engine's half: how a model's memory is laid out
  (`plan`, a `MemoryPlan`, whose context is the model's), what the settings
  mean for a model (`resolve`, into a `LocalLoad` — "auto" made a device, the
  plan made a context), which settings it reads (`controls`), its devices and
  thread count, and `create`, a `LocalInstance` of a model.
- `LocalInstance` is one loaded model: `generate`, `saveState` and
  `restoreState` of its prompt state, and `stop`. It is made by the runtime
  and told to `start` loading by `Residency`, separately, so a model it
  displaces is stopped first. The load's progress is the base class's — a
  runtime says `markReady` or `markFailed`, and what `unload` is — so every
  runtime's row and every turn's failure read the same, and a stop ends a
  load still under way for whoever waits on it.
- `Residency` is which models are loaded — see "Loading one, and when".
- `LocalClient` is the turn: serve, restore, generate, save.
- `PromptCache` is the prompt state on disk — see "Persisting the KV cache
  to disk" in `prompt-cache.md`.
- `LocalPrefill` warms through the engine — see "Prefilling the system
  prompt" in `prompt-cache.md`.

`LlamaEngine` is llama.cpp over GGUF files, on Android and Linux:
`LlamaRuntime` and its `LlamaInstance`, a server process each, reading every
control. `MlxEngine` is MLX on iOS 27 and macOS 27 where the build links
mlx-swift-lm: `MlxRuntime` and its `MlxInstance`, over the model host's
channel — see "The MLX models" in `ios/AGENTS.md` and "The model host" in
`macos/AGENTS.md`. The two engines add only
what is theirs besides: a catalog, and for llama.cpp the Add model page's
`fromLink`.

A model is its files (`LocalModel.files`), each with its own size and
SHA-256, so `FileLocalModelStore` fetches and checks any model the same way.
What the files mean once they land — what the runtime is pointed at, and the
facts read off them — is the engine's `ModelFormat`; `GgufFormat` reads the
header, `MlxFormat` the `config.json`. A GGUF model (`GgufModel`) is the
one-file case; an MLX model (`MlxModel`) is a repository's files at a pinned
commit.

Some rows are drawn from what the engine answers rather than from
`controls`: the device picker from `devices()`, the cores slider from
`maxThreads`, Add model from `fromLink`, each null where the engine has no
such choice, and the prefill toggle from there being a prefill — which
`createLocalPrefill` builds only for a runtime whose controls name
`LocalControl.prefill`. llama.cpp's does: its slot reuses any token prefix, so
the warmed body is the start of every turn. MLX's does not: its session is
carried on from by whole messages, and a warm-up's `[body, "Hello"]` is never
the start of a turn, which merges the two system messages into one.

The endpoint is composed by `modelProvidersProvider` rather than written into
`settings.json`, and it has no address to write: each model is its own process
on a port asked of the OS when it loads. It goes **first** in the list, which is
what decides a collision — `localProviderId` is the app's name, and a
`settings.json` that happens to use it is shadowed rather than allowed to take
the models' own endpoint away from them. What is stored is how to run them —
`maxLocalModels`, `localModelDevice`, `localModelContext` — and never which one,
because that is not this page's to say.

## Loading one, and when

See `models-loading.md` — how `Residency` loads, evicts and reuses a model,
what the Running models rows and the memory meter show, and how `LocalClient`
and the provider route a turn. Read it when changing loading, residency or
model limits.

## How much context, and why it is per model

See `models-context.md` — `MemoryPlan`, `BudgetPlan`, `FixedContextPlan`,
`-c`, and `DownloadedModel.defaultContext`. Read it when changing context
sizing.

## What is in the catalog, and what is downloaded

Two lists. The engine's catalog (`ggufCatalog` here) is what is offered: each entry a
download filled in ahead of time, one tap and no form. What is downloaded is
whatever is on disk, each directory with a record of what it is
(`DownloadedModel`, `model.json`) beside the weights, whatever it was fetched
from — a catalog entry, a link the user typed on the Add model page, or an entry
an older catalog offered. A model the catalog drops is therefore nothing to
migrate: it stays in the pickers and on the settings page, and runs, until it is
deleted. A directory from a build before records has its record written from
its own header the first time it is listed. The records are the core's
`ModelRecords` (`model/model_records.dart`), which the voice store shares.

Three things have to be true before a catalog row can exist: the publisher of
the file has to ship **Q4_0** — see "What the NPU actually is" in `native.md` — the GGUF's
`general.architecture` has to be one the bundled server knows, and the exact
size and SHA-256 have to come from where the file is published rather than from
a download someone did once. A link the user adds is held to none of them: the
SHA-256 is checked where one is given, and a file whose header does not say
what its context costs is refused.

Each entry is the strongest at its size: LFM3 1.7B for any phone, Qwen3.5 4B
for one with 8 GB, Ornith-1.5 9B (a Qwen3.5 9B fine-tune, so the same
architecture) for one with 12. Ornith publishes no Q4_0, so its file is
bartowski's. LFM3 is why `LLAMA_CPP_VERSION` is at least `b11951`, the first
release that reads its architecture.

**What a device is offered is measured, not listed.** `ModelBudget`
(`packages/entoli_core/lib/model/model_budget.dart`) holds a model to its
footprint — its weights and the `kvBudgetBytes` every loaded model may have —
against what the device says it can give, and the page offers only the entries
that fit (`LocalEngine.offers`). A list of devices and what each can run would
be a list to keep; the device can answer for itself. Android's RAM comes from
the tools channel (`ActivityManager`'s `totalMem`), Linux's from
`/proc/meminfo`. llama.cpp gets three fifths of a Linux machine's and half a
phone's, since a phone shares that RAM with every app it keeps alive and its
low-memory killer starts on them well short of three fifths — on a 12 GB phone
the 4B and not the 9B. Apple's comes from the handshake: Metal's
`recommendedMaxWorkingSetSize`, the GPU the window draws on too, of which a Mac
gets three quarters; on iOS also what the OS still lets the app grow by, which
is what ends an app there, and a phone gets seven tenths of the smaller. That
share is measured, not guessed: an iPhone 18 Pro with the memory entitlement
reads 8 GB of working set and 6 GB of headroom at launch, so 4.2 GB against the
4B's 3.8. An 8 GB iPhone is offered nothing, since a
model that slows the UI slows the whole phone with it. A model already
downloaded keeps its row whatever it measures, and a device that answers
nothing is offered everything.

The Running models section opens with the measure as one `SegmentedMeter`,
live and loaded or not (`LocalEngine.deviceMemory`, the per-platform reading
in `core/platform/host.dart`): the whole the share is taken of, each
running model a segment of what it takes, the models' limit a line across it,
and under it the readings the whole was made from — graphics memory and app
headroom on Apple's, RAM and what is free on Linux, RAM on Android. The rows
of what is loaded follow it. An empty
list says no model fits, against the allowance the launch measured.
