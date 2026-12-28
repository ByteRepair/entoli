# The Apple model

`AppleFmChannel.swift` and the `SystemLanguageModel` provider `AppleFm` — the
gate that keeps it to short asks, the decisions behind it and the simulator
run. See `AGENTS.md` for the Runner's other subjects and `../AGENTS.md` for the
iOS overview.

## The Apple model

`AppleFmChannel.swift` answers the `agent_chat/apple_fm` channel — `AppleFm` and
its client are the Dart half, in
`packages/entoli_app/lib/data/local/apple_fm.dart`. The model is the OS's own
`SystemLanguageModel`, composed as an ordinary provider beside the llama pool in
`modelProvidersProvider` (`appleProviderId`, an endpoint carrying its own
client), so the registry, the pickers and a chat's pinned model see a provider
like any other. No server: iOS has no exec, and the framework *is* the model —
the llama pool this build never carried is not a gap here, for once; this entry
is.

**It answers short asks and does nothing else.** The 8,192-token window is
mostly the agent's own prompt and tools — about 6k before the first message — so
a turn on it opens with a compaction every time, which is a chat that works in
name only. `ModelInfo.holdsTurns`
(`packages/entoli_core/lib/model/model_info.dart`) is the one gate — a window
below `turnContext`, 16,384 — answered by the endpoint's `holdsTurns`: the
backend resolves the model through `_resolveModel`'s `shortAsk` for the asks
that ask nothing longer (a chat's title, the suggested replies, the permission
classifier) and refuses a turn on it with a line saying so. Only the short-ask
picker (`ModelRole.shortAsk`) lists it, and the welcome tour does not count it
as a model connected — so an iOS device sets up a provider before its first
chat, or downloads an MLX model (see `../mlx.md`). Lifting it is the window or
the threshold and nothing else, once a slimmer prompt fits the window.

Three decisions worth knowing before touching it:

- **A tool call is reported and ended, not run.** `BridgeTool` forwards the
  decoded arguments over the channel and throws, and the generation is
  cancelled at the report: the agent in Dart owns the loop, because
  approvals, the recorder and the projections hang off that ownership. What
  the framework would have done with the report — feed it back to the model
  and carry on — is what the cancellation stops; that a thrown tool error
  also ends a `.allowed` generation is the hand-run's to confirm.
- **The history is seeded as text** — prompt and response entries, tool
  calls worded inline — a fresh `LanguageModelSession` per call, nothing
  held between asks. That is the parity the projection enforces for every
  other provider; what it hands over is Apple's own KV reuse, unmissed at
  the 3B-model scale this is for.
- **The context window is the model registry's constant** (`modelInfoOf`,
  8,192, read through `contextWindowOf`), not a handshake field: the
  compaction budget and the auto-compact threshold both read it there, and
  the app-wide `totalContext` guess is what everything else answers. Where
  the session reports its own counts (iOS 27 and later) they ride the done
  frame, and those are the threshold's real numbers.

The availability is asked once at launch (`platformCreateAppleFm`). The
endpoint exists where the OS *could* run the model — so a device where
Apple Intelligence is off, or its assets still fetching, sees the model and
reads the wording at first turn — and does not exist where the hardware
never will, the same honesty a build with no llama server answers with.
`SystemLanguageModel.contextSize` was not wired through: the registry
constant stands in until a reader wants a channel round trip. The framework
is weak-linked in both xcconfigs; an OS below 26 starts, and the handshake
answers `os`.

The simulator runs the model, on a Mac with Apple Intelligence on — the host's
model answers — so the bring-up is the simulator's as much as a device's: the
welcome chat's tool turns are the quick check, since they offer a nested object
(`ask`) and a string enum (the tone), the two shapes that once named a node like
its root and failed every turn. What the VM does pin is the client's own
protocol over a mock channel —
`packages/entoli_app/test/data/local/apple_fm_client_test.dart`: the streaming,
the handoff ending, the history wording, the error map.
