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
seven tenths of the smaller of Metal's working set and what
`os_proc_available_memory` says, and under the default per-app limit that is
short of even the 4B on a 12 GB iPhone. Without the entitlement, 8.0.0 shipped
with an empty On-device page.

It is a `RuntimeEngine` like llama.cpp's — see "The engine" in
`packages/entoli_app/lib/data/local/AGENTS.md` — so residency, the Running list,
the kept prompts and the prefill are the shared ones: `MlxRuntime` says what MLX
offers (how many may be resident, and whether prompts are kept; no device,
threads or context control) and `MlxInstance` is one loaded model over the
channel. A generation's frames are read by the same `ChannelGeneration` as the
system model's (`AppleFmClient`), told only that an MLX reply may make
several tool calls before it ends where Apple's ends at its one.

## What a model holds between calls

See `mlx-conversation.md` — the live `ChatSession` kept per model, the kept
prompts on disk and how thinking is split from the reply. Read it when
changing what an MLX model holds between calls.

## The channel

See `mlx-channel.md` — `agent_chat/mlx`, the handshake, the calls
`MlxChannel.swift` answers, MLX's own errors and the queue behind them. Read it
when changing the MLX channel, its calls or its failures.

The memory MLX is allowed to take is `mlx-budget.md` — `BudgetPlan`,
`MlxLimits` and `MlxBudget`, what stops a reply and what each `done` reports.
Read it when changing MLX's memory limits.

## The build

See `mlx-build.md` — the prebuilt `EntoliMLX` XCFramework, why it is prebuilt,
its pins, its module interface and the deployment targets. Read it when
changing how MLX is built or linked.
