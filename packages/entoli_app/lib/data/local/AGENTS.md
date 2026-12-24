# What runs on the device

## The startup tools

gh and Python are what a turn may count on wherever the app runs, so each
launch installs what is missing (`StartupTools`). Nothing waits on it, and a
failure is a log line and the next launch's to try again. A trigger's wake
(`ENTOLI_WAKE`) installs nothing, quitting before a download could finish.

**On a desktop they go in `<cacheDir>/tools`**, a plain directory whose `bin`
`HostTerminal` puts ahead of every command's PATH, named to commands as
`ENTOLI_TOOLS_DIR`. A chroot was the other idea and is not possible: it needs
root on Linux and macOS, Windows has none, and it would hide the user's own
tools and logins. What the machine has and can run is used instead, and the
app's copy goes once it does, since `bin` is first and would shadow it. On a
Mac without the command line tools, `/usr/bin` holds stand-ins that open an
installer window when run, so `xcode-select -p` is asked before one is.

**The machine's copy if it works, else the app's, and one PATH for everything.**
The app's tools come first on it, since they are there only where the machine has
none that work: last, a stand-in or an unset pyenv shim would hide them.
`TerminalSetup.commandPath` is the one place that order is written, and the
agent's commands and a CLI provider's program both run under it.

gh and uv are pinned releases checked by SHA-256, like every download the app
decides on; uv then fetches Python, which is why it is there, and skills use it
to install Python programs. `<name>.version` beside `bin` says which version is
there, so a new pin replaces the old copy.

**On a phone they are the Linux's own packages**, `apk add`ed once per Linux
and marked in its directory, so the marker goes when the Linux does.

What formal verification needs on top, make, ESBMC and formal-lib, is the
`verifier-setup` skill's: its script installs into the same directory, or a
guest's `/usr/local`, once the user has said yes. On a Mac its ESBMC is
Homebrew's, since ESBMC's own release loads Homebrew's libraries by absolute
path and ships none of them.

## Running a model on the device

A model downloaded here answers with no network and no account. It is
llama.cpp's own server, bundled in the APK, started when a model is picked and
bound to the loopback address — and **it reaches the agent as an ordinary
provider**, because what it speaks is the `/chat/completions` shape
`OpenAiClient` was already written for. So `LlmRegistry`, the model picker, a
chat's pinned model, `meta.json`, the projection and every tool the agent has
work unchanged, and nothing below the settings page knows a model is local.

That is what rules out the alternative, which was binding libllama through FFI
and skipping the process. A small model's idea of a tool call is a template's
worth of prose that has to be parsed back into an OpenAI call, and doing that
per model family is most of what llama.cpp's server *is*. Writing a second copy
of it in Dart, to save a subprocess on a device that is about to spend a
gigabyte of memory on weights, is the wrong trade.

### The engine

See `models.md` — how a `LocalEngine` is chosen, the shared `RuntimeEngine`, and the llama.cpp and MLX runtimes. Read it when changing an engine or its model formats.

### Loading one, and when

See `models.md` — how `Residency` loads and evicts models, and how `LocalClient` routes a turn. Read it when changing loading, residency or model limits.

### How much context, and why it is per model

See `models.md` — `MemoryPlan`, `BudgetPlan` and `DownloadedModel.defaultContext`. Read it when changing context sizing.

### What is in the catalog, and what is downloaded

See `models.md` — the catalog, link-added models, device fit and downloads. Read it when changing what is offered or how models are stored.

### What the NPU actually is

See `native.md` — Hexagon, Vulkan and how a device's accelerator is chosen. Read it when changing backend selection or build flags.

### Where it lives, and what it costs

See `native.md` — where binaries and weights live, CPU variants, threading, layer offload and the server. Read it when changing packaging, memory use or device-specific build behaviour.

### Prefilling the system prompt

See `prompt-cache.md` — how the system prompt is warmed before a turn. Read it when changing prompt splitting or warm-up.

### Persisting the KV cache to disk

See `prompt-cache.md` — `PromptCache`, `promptPrefixKeys`, eviction and cache settings. Read it when changing prompt state persistence.
