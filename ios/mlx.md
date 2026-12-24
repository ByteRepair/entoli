# The MLX models

The iOS side of MLX: catalog, runtime, conversation cache, channel, memory
budget and build. See `AGENTS.md` for the iOS overview.

The On-device page's text models here are MLX's: `MlxEngine`
(`packages/entoli_app/lib/data/local/mlx_engine.dart`) is this platform's
`LocalEngine`, and macOS's, wherever the handshake answers `mlx: true` — this
build links `EntoliMLX` and the OS is 27. Below that, or with the package
missing, the engine is `NoLocalEngine` and the page has no text section.
Requiring 27 is for the feature, not the app.

The catalog is `mlxCatalog`
(`packages/entoli_core/lib/model/local_model.dart`): the GGUF catalog's two
larger sizes in MLX's 4-bit format, each pinned to a commit with every file's
size and SHA-256, downloaded and checked by the same `FileLocalModelStore` as a
GGUF into `<cacheDir>/llm/<id>/`. Only the files loading needs are fetched.
`MlxFormat` describes a download from its `config.json`.

**The Runner carries `com.apple.developer.kernel.increased-memory-limit`**
(`Runner/Runner.entitlements`). The catalog is held to `ModelBudget.phone`,
three fifths of what `os_proc_available_memory` says, and under the default
per-app limit that is short of even the 4B on a 12 GB iPhone. Without the
entitlement, 8.0.0 shipped with an empty On-device page.

It is a `RuntimeEngine` like llama.cpp's — see "The engine" in
`packages/entoli_app/lib/data/local/AGENTS.md` — so residency, the Running list,
the kept prompts and the prefill are the shared ones: `MlxRuntime` says what MLX
offers (how many may be resident, and whether prompts are kept; no device,
threads or context control) and `MlxInstance` is one loaded model over the
channel. A generation's frames are read by the same `ChannelGeneration` as the
system model's (`FoundationModelsClient`), told only that an MLX reply may make
several tool calls before it ends where Apple's ends at its one.

## What a model holds between calls

The app sends the whole conversation on every call, and an agent's turn is
many calls, each the last plus a tool's result. Read whole each time, the
agent's prompt is half a minute of a 4B model's time per step. So
`EntoliMLX` keeps, per model, a live `MLXLMCommon` `ChatSession` and the
messages it has taken in, its own reply included (`MlxConversation`): a call
whose messages are those and more, under the same tools, sends the session
only the new ones; anything else starts a session over the whole of it. A
reply comes back as the app recorded it, so it is matched by its text and
calls, not by the ids the app gave the calls. Measured on Qwen3.5 4B: 33s to
first output for a 9,033-token prompt, 0.8s for the next step's 20 new
tokens. Qwen3.5's recurrent layers cannot be trimmed, so a cache that holds
more than the next call shares is no use to it — which an agent's turn never
asks for, since it only ever extends what came before.

The held messages are cleared while a reply is generated, so one stopped
part-way leaves a session the next call does not carry on from. The prompt
cache hears the same (`LocalInstance.keepsUnfinished`, false here): a
generation that does not finish clears what it believed the model held, so
the next turn restores the longest kept prefix from disk rather than reading
the whole prompt again. llama.cpp's slot keeps what it read, so there the
record stands. The two
system messages the agent sends are merged before they cross
(`mergeLeadingSystem`): Qwen3.5's template raises on a second.

The kept prompts are the llama.cpp ones: `PromptCache` saves after a call and
restores the longest saved prefix before, and the instance answers with
`save`/`restore` — `saveCache` and `loadPromptCacheSnapshot` — plus
a `<file>.json` beside the cache file naming the messages and tools it
covers, since a cache says nothing of which messages made it. Eviction takes
that record with the file.

The thinking is split from the reply by the model's own markers
(`reasoningConfig`), a one-message prompt rendered once per loaded model to
tell whether the template opens the thinking itself, as Qwen3.5's does — the
template's property, so not the whole conversation re-rendered every step. Everything streams: thinking,
reply text and each tool call as mlx-swift-lm parses it.

## The channel

The MLX models have a channel of their own, `agent_chat/mlx`
(`MlxChannel.swift`, `mlxChannel` in Dart), registered only where they run:
this app on iOS, the model host on macOS (see "The model host" in
`macos/AGENTS.md`). A process that never registers it cannot load a model, so
keeping MLX's GPU work out of the Mac's window process is a fact of what each
process registers rather than of which way Dart routes a call.
`AppleFmChannel.swift` stays the system model's and the app's: `handshake`,
`generate` and `cancel`. Both are `GenerationChannel`s, which keep the
generations in flight a `cancel {id}` reaches, and both end every generation
with `done` or `error`: the system model's one tool call is its `toolCall`
frame and then `done` with `finish: tool_calls`.

The handshake also says what the device offers MLX — `mlx: true` on iOS 27
and macOS 27 (`Mlx.isAvailable`), and the memory `ModelBudget` reads
(`ModelBudget.mac`, `ModelBudget.phone`). Those are the device's and the
OS's, the same whichever process asks, so the app asks them of its own
process at startup rather than starting a model host to answer. Every MLX
call goes through `EntoliMLX`'s `Mlx`, which answers on any OS and holds the
one `#available` gate; below 27 the handshake says no and Dart asks nothing
else of it.

`MlxChannel.swift` answers:

- `load {model, directory}` → `loadModelContainer(from:using:
  #huggingFaceTokenizerLoader())`, kept by `model` in `EntoliMLX`'s
  `MlxModels` — a second ask while it loads waits on the first, and a failed
  load leaves nothing behind. A failure answers a `FlutterError` whose
  message is what the settings row shows.
- `evict {model}` drops that model and empties MLX's buffer cache — the
  buffers a dropped model let go of are otherwise kept for the next
  allocation, and the gigabytes stay with the process. Emptied once, after
  the model is gone: `MlxConversation.unload` refuses new work, stops a
  generation, waits for its own operations — a generation, a save, a
  restore, each of which holds the model while it runs — and for the task
  mlx-swift-lm runs each reply in (`ChatSession.synchronize`), which a
  stopped reader only asks to stop and which holds the model and its cache
  until the generation has wound down. Only then does it drop the session
  and the model, and the cache is emptied. Not quite everything is freed by
  then — the reply task drops its hold as it exits, a moment after that
  wait returns — so with no model left the cache's limit goes to zero, and
  MLX hands back whatever is freed later as it is freed; the next `load`
  restores MLX's default. That is the only place the app touches the
  cache: while a model is loaded, it is MLX's to keep. A generation still
  running on it is cancelled first and ends with an `error` frame, code
  `unloaded`: the reply stops where the user let the model go, and the turn
  is told why rather than left waiting.
- `generate {id, model, messages, tools, temperature}` → that model's
  `MlxConversation`, which `load` must have kept: a generation never loads,
  since Dart's `Residency` is the one account of what is loaded, and one
  asked of a model not kept ends in an `error`. Messages are `role`,
  `content`, `toolCalls` (`id`, `name`, `arguments` as JSON text) and
  `toolCallId`, tools `name`, `description` and `schema`; `EntoliMLX` reads
  the maps itself (`MlxMessage(channel:)`, `MlxTool(channel:)`), the Runner
  only forwards them. It answers `reasoning`, `text`, `toolCall` (with
  `callId`) and `done` frames, or `error`.
- `save` / `restore {model, path}` → whether the prompt state was
  written or read.
- `usage {model}` → `{weightBytes, tokens}`: the weights' bytes, counted
  once, and the tokens its cache holds, which Dart prices at the model's KV
  bytes per token for the Running models row. Nil where it is not loaded.

**MLX's own errors are caught, or they kill the app.** mlx-swift's handler,
unscoped, is `fatalError`: a command buffer the GPU refused or an allocation
that failed took the app down mid-turn, and all the user saw was the Live
Activity's "Task failed". Every `Mlx` call that reaches MLX runs under
`withError` (`catchingMlx`), whose handler is task-local and so reaches
mlx-swift-lm's generation tasks, and nothing is kept from a call it failed: a
load is not kept, a reply ends in `error` with nothing held, a restore leaves
the session as it was, and a save leaves no file. A generation checks it per
chunk, since MLX goes on with arrays it never computed. The message is coded
`background` (the GPU refused off screen), `resources` (memory ran out) or
`other`, and `context` where a prompt is longer than the model has room
for. The weights are read on a dispatch queue, out of the handler's reach, so
whether they fit is the plan's to say before the load is asked for (below).

**One call at a time per model.** `MlxConversation.operation` queues its
generate, save and restore calls, first come first served: an actor lets the
next call in at every `await`, and without the queue a title asked of the
chat's own model, a sub-agent or a restore would start mid-reply and replace
the session the reply was carrying on. llama.cpp's one slot queues the same
way. A call stopped while it waits leaves the queue at once, and one handed
the model re-checks for an unload first.

**MLX runs inside a budget the app sets, and the app keeps the rest.** MLX sizes
itself from Metal's working set and keeps the buffers it frees until it holds
about 7.6 GB on a 12 GB iPhone, while iOS ends the app at 6.0 GiB there — a
JetsamEvent report's `per-process-limit`, the app frontmost, 1–3 seconds into a
4B's prefill. Qwen3.5 4B's prefill was most of it: its 256-wide heads take MLX's
unfused attention, which writes out a chunk's whole score matrix against the
conversation, about 650 MB a layer at 20k tokens with 512-token chunks. Dart's
`BudgetPlan` (see "How much context, and why it is per model" in
`packages/entoli_app/lib/data/local/AGENTS.md`) lays the measured budget out —
weights, state, prefill scratch, buffer cache, and the KV cache from what is
left, which is the context the chat compacts against — and the load carries it
(`MlxLimits`). `MlxBudget` sets MLX's soft limit and cache to the sum over the
loaded models; each reply's prefill runs at the plan's step, short enough that
its scratch fits at the full context; and a reply is stopped where its prompt or
its reply passes the context (`context`), or where MLX's own counters, active
and cache, pass the budget (`resources`) — checked after each prefill chunk,
through the prefill's progress, and after each output chunk. An evicted model's
budget stays counted until MLX has freed it, so another model's reply is not
stopped for memory on its way out. The soft limit only makes an evaluation wait
for work in flight, MLX's allocator never failing at it, which is why the stop
is the app's. Neither measures the app's free memory: the line does not move
with whatever Flutter is doing. Each `done` reports MLX's peak beside its
budget, both the process's, and a reply that came within a tenth of it is
logged, a plan short of what MLX takes. With no model loaded, MLX's limits are
its own and its cache keeps nothing.

## The build

MLX reaches the Runners prebuilt: `tool/apple/mlx/` is a package,
`EntoliMLX`, whose public face is `Mlx`, and `build.sh` builds it into
`tool/apple/mlx/dist/EntoliMLX.xcframework`, a dynamic framework per
platform (iOS, the simulator, macOS; arm64 alone, all three unless named)
that both Runners link and embed. Not run by the app build: without it neither Runner
links. Three reasons it is prebuilt rather than a package dependency of the
Runners:

- **`flutter build ios` always passes `-sdk`**, device or simulator, and
  `-sdk` overrides every target's SDK — mlx-swift-lm's tokenizer macro
  included, which has to be built for the Mac it runs on, and fails to find
  swift-syntax when it is built for iOS. The script runs `xcodebuild` itself,
  with a destination and no `-sdk`. macOS never hit it, host and target being
  one platform.
- **The macro has to be trusted**, and a release runner has nobody to click
  Trust & Enable. The script passes `-skipMacroValidation`, which is why the
  pins in `Package.swift` are exact and `Package.resolved` is committed and
  enforced: what runs is the code a person chose by bumping a number.
- **The MLX compile is minutes of C++ and Metal**, which CI caches
  (`.github/actions/apple-setup`) on the package, its pins, the script and the
  Xcode build — one slice per job, the one it ships.

The module is built with library evolution and its imports `internal`, so its
interface names nothing of MLX's — `Mlx` takes and gives its own
`MlxMessage`, `MlxTool` and `MlxEvent` — and the Runners import one module
and nothing behind it. MLX finds its Metal kernels beside its own binary before anywhere else,
so they travel inside the framework (`mlx.metallib` in the flat iOS one,
`Resources/default.metallib` in the versioned macOS one) and the app copies
nothing; the packages' resource bundles sit in the framework's resource
directory, where their accessors look. It links nothing of FoundationModels:
the system model is the app's, through `LanguageModelSession` directly.

It pins mlx-swift-lm 3.32.3 (`MLXLLM` — which
registers the architectures; without it a load fails with
`noModelFactoryAvailable` — `MLXLMCommon` and `MLXHuggingFace`) and
swift-transformers 1.3.0 (`Tokenizers`, which the tokenizer macro expands
to), and needs Xcode 27 with the Metal Toolchain component
(`xcodebuild -downloadComponent MetalToolchain`): with an older SDK the
adapter compiles out, so `EntoliMLX` is an `#error` there rather than an
empty framework that silently hides the MLX section — and both release jobs
run on the `xcode-27` image. The deployment targets are
the app's, iOS 26 and macOS 15, above the package's own floor of 17 and 14. The simulator is built arm64 alone (`ios/Flutter/Mlx.xcconfig`):
Flutter's simulator build adds x86_64, where the import has no module, and
Xcode 27 runs on no Intel Mac to want one. The macOS Runner compiles `AppleFmChannel.swift`, `MlxChannel.swift` and
`GenerationChannel.swift` by reference, the
way iOS compiles `RemindersShared.swift`.

Still owed: the licences MLX and swift-transformers ship, on the About page.
