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

**Every model on disk is in the picker, and asking for one is what loads it.**
There is no model pick on the settings page and deliberately none: which model
answers is chosen where every other model is — the app default, a chat's own
settings, the title and classifier pickers. A pick here would have been a second
place to say the same thing and the one place that could disagree with the rest.
It also means a launch loads nothing at all, where it used to spend a minute and
a gigabyte restoring a pick the user might not have been about to use.

**What is loaded leads the On-device page.** "Running models"
(`OnDeviceSection`,
`packages/entoli_app/lib/ui/settings/on_device_settings.dart`) is the page's
first section rather than a row of LLM settings, three taps deep: it is what the
page is most often opened for. Each row has an Unload button
(`LocalEngine.stop`), loading and failed rows included, beside Unload all; a
warm-up of the model it unloads stops with it, since the prefill watches the
list rather than the buttons. A ready row says what the model takes up
(`LocalInstance.usage`), asked again every few seconds while something shows it
(`runningUsageProvider`): a llama.cpp server's resident memory, read off
`/proc/<pid>/status` since each model is a process of its own; an MLX model's
weights, counted by the Swift half when it loads, and its cache as the tokens it
held when its last generation ended, at the model's `kvBytesPerToken`, since
several share one process and its footprint would say nothing of which. Both are
numbers already known rather than asked of the model: a generation holds the
model for the whole of its prompt's reading, and a figure that waits on that is
blank exactly while it would be watched. Over the rows, the header says what
they take together (`LocalEngine.footprint`): on a Mac the model host's whole
footprint, which also holds what the models share — the runtime, the Metal
device, MLX's buffer cache — and elsewhere the rows added up.

**`Residency.serve` is the only thing that reconciles what is loaded with the
settings**, and there is no second path to forget. It answers from a model
already loaded under the same `LocalLoad`, reloads one loaded under a
different one, and loads one that is not loaded at all. Settings ride in per call
rather than being held, the way `LocalShell` re-reads its environment, so a
change reaches the next turn — and pointedly not the current one, which keeps a
context edit from pulling the model out from under a chat mid-reply.

**Two may be resident, and `maxLocalModels` is what says so.** The pair is not
symmetric, which is the whole reason the setting is worth having: a 0.8B naming
chats beside a 4B answering them costs far less than the 4B twice. Past the cap
the least recently served is stopped first, and stopped *before* the new one
starts — overlapping them would put two sets of weights in memory at once, which
is the thing the cap exists to prevent. Two is the ceiling rather than a number
to type: each is a process holding its own weights and its own `kvBudgetBytes`,
and a phone that could hold three is not the phone this is written for. With the
cap at one and a title model set, the two evict each other every turn; that is
the honest cost of one, and the reason to raise it.

**The client is what routes**, not the registry. An engine's client,
`LocalClient`, reads the model out of the request, serves it, and hands the
call to that model's `LocalInstance` — for llama.cpp an `OpenAiClient` on its
server's port, made once per server. **It rides on the provider rather than on
the registry**: `OnDeviceProvider` is an `LlmProvider` whose `client` is the
engine's, as `AppleFmProvider`'s is the framework's channel, so the registry never
compares a provider id against a reserved name — it knows nothing about who
its providers are. A
turn sent at a loading model waits; a turn sent at a model that will never load
gets the server's own last words as an `LlmException`, which for a model too
large to fit is the only place that is said at all.

The provider's `baseUrl` is empty, and that is not a placeholder standing in for
a real one — there is no single address for "on-device". Nothing reads it, since
the endpoint carries its own client, and an empty string keeps the registry's
cache signature still while servers come and go underneath it.

## How much context, and why it is per model

**The context is the runtime's `MemoryPlan`, and it is the chat's window.**
`OnDeviceProvider.modelInfo` answers a downloaded model's `context` from
`LocalEngine.contextOf`, so `contextWindowProvider` takes the smallest of
models.dev's (none, on the device), Total Context, and this: the device's
limit wins wherever it is the lowest, which on a phone it is, and auto-compact
fires at its share of it. The summarizer and the classifier read the same
number. `FixedContextPlan` is llama.cpp's, below. `BudgetPlan` is MLX's: the
measured `ModelBudget`, shared equally between the `maxLocalModels` that may
be resident, holds the weights, the fixed state, the prefill's working memory
(`scratchBytes`), MLX's buffer cache (`cacheBytes`) and the KV cache, which
gets what is left and so decides the context. Nothing of it is a margin taken
from the rest of the app, which keeps what the budget leaves. The shape is
read off the model's `config.json` (`MlxConfig`). A plan with less than
`minimumContext` left is a model that will not load, said on its row before
the channel is asked — naming the setting where the share is small because
two may stay loaded — and has no window rather than a window of nothing.
Plans compare by value, and a model asked for under a different one (a new
share) is loaded again. A device that measured nothing gets a
`FixedContextPlan`: a Mac's models what they were trained on and MLX its
defaults, an iPhone's a refusal, since there a budget is the only thing
keeping the app alive. The catalog is offered by the runtime too
(`LocalRuntime.offers`): MLX offers what `BudgetPlan.floorOf` fits, the
weights and what MLX needs beside them, since an entry has no config yet to
plan the rest from.

**`-c` is always passed.** llama.cpp's `--fit` would otherwise size it, and on a
phone that is wrong in a way it is not on a desktop: the CPU backend reports
`free` as every physical page (`ggml-cpu.cpp`, and it says so in a comment), so
the context would be fitted against the phone's whole RAM rather than against
what Android will let this app keep resident. A KV cache sized that way is an
app the low-memory killer takes.

**The default is the model's own**, `DownloadedModel.defaultContext`:
`kvBudgetBytes` divided by what one token of *that* model's KV cache costs,
rounded down to a power of two and never past what it was trained on. The cost
is K and V for every layer with attention heads, f16, read off the downloaded
file's own header (`data/local/gguf.dart`) rather than guessed from the
parameter count, which does not decide it — and rather than written into the
catalog, so a model added by link is sized the same way. `head_count_kv` is one
number for every layer or, in a hybrid such as LFM3, a list where a convolution
layer has none. LFM3 1.7B costs 22 KiB a token and Qwen3.5 4B 128 KiB, so the
same gigabyte buys 32,768 tokens on one and 8,192 on the other.

It matters more than it looks, because the agent's own prompt is not small: the
system prompt and the tool schemas are about 2,700 tokens before the user has
typed anything. The 4,096 this used to default to left roughly one exchange.

The Context setting overrides it for every model at once. That is the honest
shape now that any downloaded model can be the one a turn asks for — there is no
longer a single picked model for a per-model override to attach to.

## What is in the catalog, and what is downloaded

Two lists. The engine's catalog (`ggufCatalog` here) is what is offered: each entry a
download filled in ahead of time, one tap and no form. What is downloaded is
whatever is on disk, each directory with a record of what it is
(`DownloadedModel`, `model.json`) beside the weights, whatever it was fetched
from — a catalog entry, a link the user typed on the Add model page, or an entry
an older catalog offered. A model the catalog drops is therefore nothing to
migrate: it stays in the pickers and on the settings page, and runs, until it is
deleted. A directory from a build before records has its record written from
its own header the first time it is listed.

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
live and loaded or not (`LocalEngine.deviceMemory`, a `DeviceMemory` per
platform in `core/platform/host.dart`): the whole the share is taken of, each
running model a segment of what it takes, the models' limit a line across it,
and under it the readings the whole was made from — graphics memory and app
headroom on Apple's, RAM and what is free on Linux, RAM on Android. The rows
of what is loaded follow it. An empty
list says no model fits, against the allowance the launch measured.
