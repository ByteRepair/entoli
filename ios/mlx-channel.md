# The channel

`agent_chat/mlx` — which process registers it, what its handshake says, the
calls `MlxChannel.swift` answers, and the errors and queue behind them. See
`mlx.md` for MLX's catalog, runtime, conversation cache, budget and build.

## The channel

The MLX models have a channel of their own, `agent_chat/mlx`
(`MlxChannel.swift`, `mlxChannel` in Dart), registered only where they run:
this app on iOS, the model host on macOS (see "The model host" in
`macos/AGENTS.md`). A process that never registers it cannot load a model, so
keeping MLX's GPU work out of the Mac's window process is a fact of what each
process registers rather than of which way Dart routes a call.
`AppleFmChannel.swift` stays the system model's and the app's: `handshake`,
`memory`, `generate` and `cancel`. Both are `GenerationChannel`s, which keep
the generations in flight a `cancel {id}` reaches, and both end every
generation with `done` or `error`: the system model's one tool call is its
`toolCall` frame and then `done` with `finish: tool_calls`.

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
- `generate {id, model, messages, tools, temperature, maxTokens}` → that
  model's `MlxConversation`, which `load` must have kept: a generation never
  loads, since Dart's `Residency` is the one account of what is loaded, and
  one asked of a model not kept ends in an `error`. Messages are `role`,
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
- `voiceLoad {model, kind, type, directory, budget}` / `voiceEvict {model}` →
  a voice model in `MlxSpeech`, kept apart from the text models;
  `transcribe {model, samples, rate, language?}` → the text, with Float32
  samples; `synthesize {model, text, voice?}` → `{samples, rate}`, which Dart
  wraps as a WAV. Off screen both refuse, as `generate` does. They do not queue behind a text model's generation, so a spoken turn and
  its reply share the GPU.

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
whether they fit is the plan's to say before the load is asked for (see
`mlx-budget.md`).

**One call at a time per model.** `MlxConversation.operation` queues its
generate, save and restore calls, first come first served: an actor lets the
next call in at every `await`, and without the queue a title asked of the
chat's own model, a sub-agent or a restore would start mid-reply and replace
the session the reply was carrying on. llama.cpp's one slot queues the same
way. A call stopped while it waits leaves the queue at once, and one handed
the model re-checks for an unload first.
