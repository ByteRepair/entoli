# The iOS half

## The icon

`Runner/entoli.icon/AGENTS.md` is a symlink into the macos half: the Icon
Composer package both Apples compile the app icon from — one file for iOS and
macOS, its layers generated from `packages/entoli_app/assets/icons/cookie.svg`,
the launcher switching being Android's `activity-alias` alone so only the
default has a copy here.

## Export compliance

The app is in the middle row of Apple's table: **industry-standard algorithms
not provided by the OS**. Sync's own layer is ChaCha20-Poly1305 with X25519
and Ed25519 from the `cryptography` package, WebRTC brings its own DTLS and
SRTP, and Dart's HTTPS is the engine's BoringSSL rather than `URLSession`. None
of it is proprietary, so there is no CCATS; the one document that row asks for
is a **French encryption declaration** (ANSSI), and only for distribution on
the App Store in France.

So `ITSAppUsesNonExemptEncryption` is `false` in `Runner/Info.plist` **on the
condition that France is excluded from the app's availability** in App Store
Connect; with France out there is no documentation to provide, and the key is
what stops App Store Connect asking on every upload. Adding France means filing
the ANSSI declaration first, uploading it under App Information → App
Encryption Documentation, and then setting the key `true` beside the
`ITSEncryptionExportComplianceCode` Apple issues on approval. The note lives
here rather than as a comment beside the key because Xcode rewrites
`Info.plist` without its comments.

## iCloud

`Runner.entitlements` names the CloudKit container and push that iCloud Sync
runs on (see `packages/entoli_cloud/lib/AGENTS.md`), and `Info.plist` the
background mode that lets a push wake the app. The App ID has to have iCloud,
with the container `iCloud.io.byterepair.entoli`, and Push Notifications, or
an export is refused; the container's schema has to be deployed to production
in CloudKit Console, or a release can read no note.

## Privacy declarations

App Store processing reads the binary, not the UI, so a key is owed for
whatever is linked, offered or not. `NSCameraUsageDescription` is the
prompt the pairing scanner and the composer's Camera raise, one string for
both, and would be owed even without them, since
`mobile_scanner` and WebRTC link `AVCaptureDevice`; an upload without it is
refused. `NSPhotoLibraryUsageDescription` is owed the same way, for
`image_picker`, though the composer's Image never raises it: PHPicker asked
without full metadata hands over only what was picked, with no prompt.
`NSLocalNetworkUsageDescription` is the wording of the prompt the first
local-network connection raises: the same-LAN pairing (`SignalingServer`
listens on `0.0.0.0` here too), sync over the LAN after it, or a provider the
user runs on their own network (an Ollama or LM Studio at a LAN address).
`NSLocationWhenInUseUsageDescription` is the prompt the Location integration
raises when the user switches it on (Settings > Integrations), and only then;
CoreLocation is `entoli_integrations`' and is not a required-reason API.
The other integrations' strings are the same kind, each raised only when its
switch is turned on: `NSCalendarsFullAccessUsageDescription` and
`NSRemindersFullAccessUsageDescription` for the calendar and its tasks,
`NSAlarmKitUsageDescription` for the clock, `NSAppleMusicUsageDescription` for
the music library. Mail and Messages are compose sheets and ask nothing.

`Runner/PrivacyInfo.xcprivacy` declares the required-reason APIs the Runner
binary itself calls — the force-loaded iSH core above all — which the plugins'
and frameworks' own manifests do not cover: `stat`/`fstat`/`lstat`/`fstatat`
as file timestamps (C617.1, inside the container), `fstatfs`/`fstatvfs` as
disk space (85F4.1, the guest's `df`), and `mach_absolute_time` as boot time
(35F9.1, elapsed time). Its tracking and collected-data entries are empty
because `PRIVACY.md` says so, and they follow it rather than this file. A new native library or plugin wants its
undefined symbols checked against Apple's list (`nm -u` on the built
binary) and a reason added here for any new category.

## Why no host shell

iOS refuses an app a child process. `fork`, `exec` and `posix_spawn` are denied
by the sandbox, and no entitlement — App Store, AltStore or Developer Mode —
changes that short of a jailbreak. So the shell every other platform has, the
one that does `Process.start` of `/bin/sh` or a bundled `proot`, cannot work
here at all. An iOS build with no answer to that is one where every command the
agent runs fails, which is the whole of why this platform ships an emulator
instead.

The emulator is iSH, a git submodule under `tool/ios/ish/src/` (shallow —
`shallow = true` in `.gitmodules`, so `git submodule update --init` fetches
one commit, not the full history) and built as a static library linked into
the app (see "The iSH driver" below). The submodule is our fork,
`ByteRepair/ish`, on its `linuxkit` branch:
[ios-linuxkit](https://github.com/rcarmo/ios-linuxkit), which is iSH with an
AArch64 guest, as one snapshot commit, and what Entoli changes in it a commit
each on top, rather than patch files applied here. A snapshot because upstream's
history carries workflow files, which a push needs the token's `workflow` scope
for; the commit names the upstream revision and the pull requests it holds.
**`linuxkit` is never force-pushed**: every commit an Entoli commit has pinned
must stay reachable, or an old checkout's shallow fetch of it can fail, which is
also why the branches pinned before it stay. It runs a Linux
userspace **in-process**: no child process, and no writable-executable memory
either, which is the other iOS ban. iSH's threaded-code interpreter is a table
of function pointers with tail-calls rather than a JIT that emits machine code,
which is exactly what lets it run on a stock, non-jailbroken device. The guest
is the same arm64 Alpine Android runs — see "The rootfs". ios-linuxkit's native
JIT and its ahead-of-time translations are left out of the build: the first
wants executable memory, and neither has been shown stable on a device.

**The interpreter takes faults on purpose**: a gadget that reaches a stale TLB
entry or a copy-on-write page faults on the host, and a `SIGSEGV`/`SIGBUS`
handler (`ish_app_native_fault_install`, in `ish_boot`) replays it as the
guest's. Without it the first such fault takes the app.

## The iSH driver

`IshShell` is the iOS `Shell`, the way `LocalShell` is the desktop-and-Android
one. It does not extend `LocalShell`: `LocalShell`'s persistent session is a
single child process whose stdin is fed base64 lines and whose stdout is read
for a marker, and iOS has no child process to be. `IshShell` carries its own
session map, each entry an iSH handle driven through `dart:ffi`, on a
long-lived background isolate so a guest command does not block the UI.

The dispatcher script `LocalShell` uses — the trap that turns a Ctrl-C into a
130 while the shell survives, the `EXIT` trap that reports where `exit` left
it, the base64 line that keeps a multi-line command from stealing the queue —
is shared, lifted to `packages/entoli_core/lib/model/shell.dart` so both shells
read one source of truth. iSH runs it inside the guest's own `/bin/sh`, which is
what makes a `cd` or an `export` in one command stick for the next, the same
contract the agent is told on every other platform.

iSH's `current` is thread-local and the workers call in from whatever Dart
pool thread they land on, so the bridge does its own guest work (the binds,
the `cwd` open) as init and hands the thread back to init once a child is
started: left on the child, `current` names a dead task after that shell
exits, and the next session's bind faults on its freed `fs`. That was a
device crash on the second command after Byte Repair's launch checks.

A CLI provider's program (`ish_pipe_init`) gets its stdio as host pipes typed
`S_IFIFO` in the guest: an ad-hoc fd's stat is otherwise zero, and Node takes
a stdin of no type as already ended, so Claude Code exited 0 unread. What is
written to it is queued, not written: `ish_pipe_write` copies the bytes onto a
queue a thread of the session's writes whole and in order, since a new
session's first line is the whole conversation since the last compaction, and
one blocking `write(2)` held the main isolate until the guest had read it all.
The thread shares the queue and outlives the session while a write is still
blocked on a program that holds the pipe without reading.

## Bring-up status

The app launches and runs on an iOS simulator, with the emulator linked: the
startup chain (data directory, secrets, the bundled skills' self-heal) runs
end to end, the UI renders, and the FFI entry points resolve at runtime —
`ishLinked` true, `ishBridge` and `ishFakefsifyFn` non-null,
evaluated in the running app over the VM service.

1. **Install a rootfs and run a command — done, on the simulator.** The
   rootfs half ran end to end (fetch, SHA-256 check, in-process unpack,
   `.complete` marker), and the first command through the guest has since
   run: a `!uname -a` bypass turn and a full agent turn through the `bash`
   tool both came back rc 0 with iSH's own uname string, cwd
   `/root/chats/<id>` — `ish_boot`/`ish_session_init`/`ish_session_run`
   exercised end to end, on record in the chat's `conv.jsonl`. What the
   simulator cannot answer is the device half of it, which is the next item.
2. **The link wiring is xcconfig, not CocoaPods.** `ios/Flutter/Ish.xcconfig`,
   which Debug and Release both include, force-loads the right
   `IshCore.xcframework` slice per SDK and name the system libraries
   (`-lz -lbz2 -lxml2 -lsqlite3 -liconv`) a podspec would have carried; there is
   no Podfile. The framework itself is built by `tool/ios/ish/build.sh` (LLVM's
   clang and lld wanted for the vdso; `brew install llvm lld`, both keg-only and
   not on PATH by default). `tools/fakefsify.c` is deliberately not compiled —
   its `main()` collides with the app's; `tools/fakefs.c`'s `fakefs_import` is
   what `ish_fakefsify` wraps. The app build never runs `build.sh`, so a local
   `dist/` is whatever was built last: after `ish_bridge.c` changes, run it
   again, or the app links a bridge without the new entry points and the
   lookup throws (CI's cache is keyed on the bridge, so a release rebuilds).
   Each looked-up name is kept by hand — `Ish.xcconfig`'s `ISH_KEEP_NAMES`
   against the dead-strip, on for arm64 alone since the x86_64 simulator slice
   links no iSH, and `Release.xcconfig`'s `STRIP_STYLE` against the archive's
   strip, both saying why — and `test/data/local/ish_test.dart`
   fails when the list and `ish_ffi.dart`'s lookups disagree; `nm -gU` on
   the archived `Runner` is how to see that every name is there.
3. **The runtime path on a real device.** The IshShell/FFI/dispatcher chain
   has only answered on the simulator so far; a device run is the step left
   before a store build.

## The interrupt, and its escalation

`IshShell` delivers a stop on the calling isolate, not through the worker:
the worker parks in a run's poll/read loop for the whole of the command, so
a message to it would queue behind the run it is meant to end. The bridge's
`ish_session_interrupt` is a `send_group_signal` to the shell's process
group — every init child is its own session leader, so the group is the
shell and the command it runs, the Ctrl-C LocalShell sends; looked up under
`pids_lock` by the guest pid, never a task pointer that dies with the shell,
and honoured by the guest's interpreter threads at their next scheduling
point — so a direct FFI call over the session handle's address (which
`init`'s answer carries to the caller) is the same call, delivered on time.

Output rides the loop as it happens: every read the worker makes is resolved
by [IshRunBuffer] — the marker parse, the bridge's own C until now — and
what cannot be marker text goes to the run's watch at once, so a command's
output appears in the chat while it runs, the contract the host shell keeps.
The marker's parse is the suite's now (`ish_session_test.dart` pins it over
a fake transport at byte level, splits included), and the reply keeps the
bridge's 64 KiB head cap for what the model sees. The loop still parks
between chunks, which is what makes a message-queued stop wrong.

A guest that ignores the SIGINT is answered a second later by its
escalation, `ish_session_hangup`: SIGKILL to the group, and one byte
dropped into a wake pipe the run polls beside its stdout. The byte is what
returns the worker: a child that left the group can hold the guest's write
end for its own life — without the byte, a hung-up run would wait on the
child rather than on the second. The read end is not closed there: the
worker may be reading it, and a close from another thread hands its number
to the next open. The run returns "did not complete" and hands teardown back
to the queued destroy, which closes every pipe end. A session closed with a
run still pending is hung up first, for the same reason a stop is not
posted: the destroy would otherwise queue behind the run.

A run the guest answers within the second — the SIGINT honoured, rc 130 —
leaves the session standing, cd and exports with it. On a timeout that is a
deliberate split from LocalShell, whose escalation kills the group at the
command's own sentinel to reach what ignored the interrupt; the guest's
session state is worth the survivors here, and the one-shot (no session
state to keep) escalates whichever way, LocalShell's side. For a stop the
contract is the same one LocalShell keeps: the escalation answers a run
still pending at the second, and nothing else.

The session and one-shot logic over this seam is pinned by
`packages/entoli_shell/test/ish_session_test.dart` over a fake transport; that
a real guest honours the 130, that a hangup unblocks the loop, and that output
arrives live is the simulator's hand-run, like the wire — witnessed on this
build: the stop ends a running command at once, the escalation answers a
SIGINT-ignoring one on its second, and output reaches the chat while the
command still runs.

The worker itself is spawned single-flighted (`IshWorker._ensure`), which is
also where the review's spawn race died, and it fails every pending reply
when it dies so a crashed FFI call cannot leave a turn hanging. Every
session and every one-shot run
owns a worker of its own, so one chat's command does not wait on another
chat's — what the emulator serializes for them is only the boot itself
(`IshWorker._ops`), since the bridge's boot and binds are the C
state two isolates could reach at once; the runs stay parallel, each
interpreter being its own task.

## Voice mode

Voice mode is Apple's engines, behind the same `agent_chat/voice` contract
`VoiceChannel.kt` answers on Android — `VoiceChannel.swift`, which lives in
`macos/Runner/` and is compiled into both Runners the way
`RemindersShared.swift` is, its `AVAudioSession` half under `#if os(iOS)` —
and the Dart `Native*` strategies shared with `android_voice.dart`.
Recognition is on-device `SFSpeechRecognizer` only and synthesis is
`AVSpeechSynthesizer`, so no audio leaves the device — the transcript does, to
the chat's model like any typed message, which is what both usage strings say —
and the languages the settings offer are the on-device intersection.
`NSMicrophoneUsageDescription` and `NSSpeechRecognitionUsageDescription` are
the two keys this rides on; both grants are asked at the first listening turn
and a refusal is the session's failure to show, not a state anything
remembers. Endpointing is level-based (the shortcut the Touch-to-speak toggle
covers), there is no sherpa here, and `Voice.hasModelCatalog` is what takes
the catalog and the Assistant section off this platform's settings. The
simulator cannot run the recognizer on the iOS 26 line at all — no dictation
"Assistant" assets exist there in any mode, and the task dies with
`kLSRErrorDomain Code=300 "Failed to initialize recognizer"` — so voice's
hand-run was always a real device's, the same hardware run the commands want;
the grants, a spoken turn, mute and read-aloud are its recipe.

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

**It names chats and does nothing else.** The 8,192-token window is mostly
the agent's own prompt and tools — about 6k before the first message — so a
turn on it opens with a compaction every time, which is a chat that works in
name only. `isTitleOnlyModel`
(`packages/entoli_core/lib/model/local_model.dart`) is the one gate: the
backend resolves it for the title's ask alone and refuses a turn on it with a
line saying so, only the Title LLM picker (`ModelRole.title`) lists it, and the
welcome tour does not count it as a model connected — so an iOS device sets up a
provider before its first chat, or downloads an MLX model (below). Lifting it is
the predicate and nothing else, once a slimmer prompt fits the window.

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
- **The context window is the model registry's constant**
  (`contextWindowOf`, 8,192), not a handshake field: the compaction budget
  and the auto-compact threshold both read it there, and the app-wide
  `totalContext` guess is what everything else answers. Where the session
  reports its own counts (iOS 27 and later) they ride the done frame, and
  those are the threshold's real numbers.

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

## The MLX models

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

### What a model holds between calls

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

### The channel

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

### The build

MLX reaches the Runners prebuilt: `tool/apple/mlx/` is a package,
`EntoliMLX`, whose public face is `Mlx`, and `build.sh` builds it into
`tool/apple/mlx/dist/EntoliMLX.xcframework`, a dynamic framework per
platform (iOS, the simulator, macOS; arm64 alone, all three unless named)
that both Runners link and embed. Not run by the app build, as iSH's is not: without it neither Runner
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

## The rootfs

The Alpine a device downloads is the **aarch64** minirootfs Android's arm64
devices run, as `alpineEmulated`: a catalog entry of its own whose one image is
under `EmulatedLinux.key`. Its id is its own too, so that an x86 Alpine a build
on an earlier emulator installed (`alpine`, `alpine64`) is never run as this
one; `EmulatedTerminal` answers that such a pick is no Linux at all, and the
next launch's setup installs this one in its place (`AlpineSetup.repeats`) as
`deleteX86Leftovers` deletes that one. `EmulatedLinux` is the `LinuxHost` that says so: what iOS is
offered and which image it fetches, where Android's is `ProotLinux` over its
ABI. It is unpacked into
iSH's fakefs, the SQLite-backed filesystem iSH models in-process, and the
unpacking cannot use the system `tar` (the same exec ban): `FileRootfsStore`'s
`tar` callback is iSH's own `fakefsify` tool, linked in, which converts a
libarchive tarball into the fakefs layout without spawning anything.

## The workspace inside the guest

iSH has its own userspace filesystem (the fakefs the rootfs is unpacked into),
and the model is told the same masked view of the workspace Android's proot
guest gets: the project workspace is bound at `/root` (`bind_workspace` in
`ish_bridge.c`, a `realfs` mount — the same clean path proot's
`-b $home:/root` gives it), so the chat's own workspace is
`/root/chats/<id>`, `HOME` is `/root`, and the prompt says `~`. The prompt,
the file tools and the shell all read the mask from the same two members —
`IshShell.guestRoot` and `IshShell.homeFor` — the way they read the driver's
on Android, and `resolveWorkspacePath` translates `/root/...` back to the
host paths the app's own `dart:io` uses.

Beside the mask, the app's whole data directory is bound at its own absolute
host path (`bind_data_dir`, a second `realfs` mount), so a host-shaped path
still resolves inside the guest — the fallback spelling, not the one the
model is given. Both binds are made in `ish_session_init`, before the shell's
working directory is opened; a bind that does not land is logged and the
shell starts anyway. A realfs mount holds the directory it was made on, not
its path, so the workspace bind is made again when the directory at the path
is another one (its device and inode, not its name) — a workspace deleted
and made again, as Byte Repair's delete does — and `IshShell` makes the
workspace before each start, since there is nothing to bind otherwise.

The guest has one mount table for every session, so `/root` names **one
project at a time**. The data-dir bind is made once per process; the
workspace bind is made again whenever a session asks for a different
project. `IshShell` decides when that may happen (`_claimHome`): a command in
another project closes the bound project's idle sessions — their next
command starts cold, at the chat's own directory — and the bridge unmounts
the old `/root` (or, where a dying shell still holds it, shadows it with the
new one); a session or one-shot of the bound project still running makes
the other project's command fail with a "run this again" rather than move
`/root` under it. Chats of one project share `/root` freely. Per-project
guest paths were the alternative, and were not taken: `guestRoot` is one
value every caller (prompt, file tools, composer) reads without a project.

The rootfs itself is mounted once per process, at the first command. A Linux
installed where none was reaches the next command; a different one picked,
or the same one reinstalled, after the guest booted takes a restart —
`IshShell` refuses a command whose rootfs is not the one it booted with and
says so, and a reinstall in place is not something it can see. The fakefs root is mounted by
`mount_root(&fakefs, rootfsDir/data)` in `ish_bridge.c`'s `ish_boot`, the
way the app's own boot mounts `<root>/data` (`fakefs_mount` asserts the
source ends in `data` and derives the sibling `meta.db` from it).

iSH's `iosfs` (`mount -t ios`) is the mechanism for a user-picked external
folder, the Files-app picker a `UIDocumentPickerViewController` presents. It is
not used here: the agent's workspace is the app's own data dir, which needs none
of that. It is reserved for a future optional feature, and reusing it would mean
substituting Entoli's own view controller for the `currentTerminalViewController`
iSH's shell expects as the picker's presenter.

**A guest's file lock never reaches the host.** iOS kills an app suspended
while it holds a lock on a file in an App Group's container (`0xdead10cc`),
which is where the workspaces are, and a guest program may hold one for as long
as it runs. The fork keeps `flock` in the guest's kernel, as `fcntl` locks
already were; `tests/arm64/fs/run-flock.sh` there checks it from the host. The
guest knows a file by its mount, so a lock taken under `/root` does not exclude
one taken through the host path. The rootfs's own database does lock on the
host, and may only because it is outside the App Group.

**What the app keeps read-only stays read-only in the guest.** A chat's
`resources/` and the skills and agents directories — `Shell.start`'s
`readOnly`, the one
list the backend builds for every shell — are bound read-only at their own
host paths (`bind_read_only`, through `ish_session_init`'s `read_only`), over
the data-directory bind
that already reaches it: the longer mount point wins the lookup. Upstream
records `MS_READONLY_` and only ever shows it in `/proc/mounts`;
a commit on the fork's `linuxkit` branch makes the generic filesystem layer
refuse a write,
create, unlink, rename, link, mkdir, rmdir, `chmod` or truncate through such a
mount with `EROFS`. The host's modes refuse most of that already, since a
realfs mount calls the host's own `open`; what the mount adds is `chmod`, which
the owner may always do and the guest's root otherwise would.

## The workspaces in the Files app

Android's `WorkspaceProvider` (see "The workspaces in the Files app" in
`android/AGENTS.md`) has a twin here: `ios/WorkspaceProvider/`, a File
Provider extension (`NSFileProviderReplicatedExtension`) that puts the same
tree under "Entoli" in Files' Locations, its domain named Local Workspaces:
this device's, with room beside it for a domain per synced device. The tree
is the disk's: the root is every project, a project is its workspace, and its
`chats/` is a Chats folder holding a folder per chat named by its title. So a
title can collide only with another chat's, never with what the workspace
holds; chats that share a title each get their id in brackets after it,
Files keeping one name per folder. Chats holds only the app's chats: an item
added to it stays on the device.

**The data directory lives in the App Group** (`group.io.byterepair.entoli`),
because the extension is a process of its own and sees nothing of the app's
container. `entoli_paths` asks `path_provider_foundation` for the group's
container and has `relocateDataDir` (`migrations.dart`) move a
`Documents/entoli` from before into it, once. Where the move fails the app
runs from Documents and Files shows nothing until a launch where it lands. Both targets carry the group's entitlement, so the group has to exist
for the team in the developer portal; the release job ad-hoc signs the
extension with its own before the export, as it does the app.

**Writable, as Android's is.** What Files adds, edits or deletes inside a
workspace lands in it: `createItem` writes the file or folder, `modifyItem`
swaps new contents in, `deleteItem` removes the item. The root has no
directory to write to, so an item added there stays on the device
(`excludedFromSync`), and the projects, Chats and the chats' own folders
cannot be deleted (`isFixed`). Nothing can be renamed or moved: an
identifier is the item's path, and the system wants it to outlive both.
The root still says it takes children, because a replica
folder the system may not add to is one it cannot fill (`cannotSetMetadata`,
EPERM, on the iOS 27 simulator).

**Nothing tells the extension a workspace changed**, since the agent's
commands write straight to the disk. So the working set is computed:
`KnownFolders` keeps, in the extension's own container, every folder the
system has listed and the version of each child it was given, and a pass over
the working set lists those again and reports the difference. The app signals
it when it goes to the background, which is when Files is about to be opened,
and before Show in Files.

**Show in Files** is `IosFileHandoff` over `agent_chat/files`, answered by
`FilesChannel.swift`: it opens `shareddocuments://` at the path of the
folder's user-visible URL, the nearest folder the tree holds
(`WorkspaceNode.of`), falling back to the provider's root.
`WorkspaceTree.swift` is compiled into the Runner as well for that.

A new location is added switched off, and Files asks to turn it on at the
first tap. The domain is added on every launch, a no-op where it is there.
On the simulator a domain outlives the app's uninstall, and one removed and
re-added in quick succession can be left user-disabled and hidden from Files;
a different domain id is the way out there, a reinstall is not.

## Triggers

iOS refuses the process wake every other scheduling clock is — AlarmManager,
launchd — and a scheduled local notification runs no code. What the platform
does have is the due-moment notification, and that is what the clock is:
`IosReminderAlarms`
(`packages/entoli_app/lib/data/local/ios_reminder_alarms.dart`) behind
`agent_chat/reminders` and `RemindersPlugin.swift` — the arm, cancel and prune;
the notification half (posting, permission, the tap route, the present policy)
is `macos/Runner/RemindersShared.swift`, one file both Runners compile, the iOS
project referencing it across the tree. iOS keeps 64 pending requests and drops
the rest silently, so an arm that lands at the limit says so in the device log.
A one shot or a timer arms a `UNTimeIntervalNotificationTrigger`; a repeating
schedule arms a `UNCalendarNotificationTrigger` on the repeat's components —
wall-clock anchored and coalescing what a sleep swallows, the property the
`calendar` parameter of `ReminderAlarms.schedule` exists for launchd's sake. The
arm carries the trigger's label and chat id, because the notification's title
and tap route are fixed at arm time: nothing composes them later, there being no
process to compose them in.

`schedules` answers true — the system clock does deliver the moment with the
process dead — which is also what arms `ClockKind`'s diff. The turn itself
runs at the next open: the launch catch-up every missed fire already lands
in, worded "Ran late" where the wait was long. A tap of either notification
is a launch: `didReceive` stashes the chat id the pendingOpen split holds
until Dart's first `takeOpenChat` drain, the macOS plugin's shape. There is
no fire half — `fired` is empty, `takeFired` answers nothing, `doneFiring`
was holding nothing. `exactAllowed` answers true (there is no exact-alarm
permission to deny; authorization is the one gate and `notificationsAllowed`
asks it), and `canHoldTurn` answers the foreground state: a fire claimed in
the brief window after backgrounding is handed back and re-armed a
notification rather than half-run.

The prune is `getPendingNotificationRequests`: the centre enumerates its own
requests, so `staleCodes` answers the arm codes nothing wants, and `cancel`
clears the code's delivered notification beside the pending one — leaving a
delivered one behind says a trigger is there when its tap runs catch-up to
nothing. Identifiers are namespaced, `trigger.<code>` for an arm and
`chat.<id>` for a completion post, so the stale parse never sees a
completion's.

Coverage is the simulator hand-run — the suite holds no Swift tests, like
voice's receipt elsewhere here was the device's. The recipe: create a trigger
a minute out, background or kill the app and wait for the delivery, then tap
it and watch the catch-up run with the completion notification following.
With the app foreground instead the arm stays quiet — `willPresent` shows
none of it, the app's own clock running that fire a moment behind the
system's — and the completion banner answers.

## Byte Repair in the guest

What a setup can run in here is the guest alone — the "Host" env is no shell
at all, which is the gate iOS's banner asks for — and it installs into the
base Alpine the shell already runs: IshShell builds no per-project rootfs
copy, so `apk`'s installs land in what every chat on the device shares, and
the environment delete takes the workspace and marker but no host tree for
the tools. Import is the one that has no answer at all: the guest's
filesystem is the fakefs, which no host path reaches. The guest runs
ESBMC's own arm64 Linux release; it is unpacked in the workspace, where the host
does the unzip, and moved into `/usr/local/bin`.

## Tools the host runs

The emulator interprets every instruction, so a CPU-bound tool is tens of
times slower in it than on the device: unzipping ESBMC took six minutes in
the guest, and a download is TLS decrypted the same way, 240 MB of ESBMC
sitting on "Downloading" for minutes. `unzip`, `tar`, `wget`, `curl` and a
recursive `grep` are therefore the host's where they can be, for the setup
script and for an agent's own commands alike.
`HostTools` (`packages/entoli_shell/lib/host_tools.dart`) puts a shim for each in a host
directory the bridge binds writable at `/run/entoli` (`ish_set_host_calls`,
once, as the guest boots), first on the guest's `PATH`. A shim leaves its
arguments and working directory in `/run/entoli/calls/` and waits; Dart,
which looks there only while a guest command runs, renames the request to
say it has it, extracts with `package:archive` or searches on an isolate,
or downloads with the app's own HTTP client, and writes back the exit code
and what to print.

**A download takes only what a file is fetched with**: wget's `-q`, `-T`
and `-O`, curl's `-fsSL`, `--connect-timeout`, `--retry` and `-o`, one http
or https URL. Output to stdout, a method, headers, a body or a resumed
transfer is the guest's tool's. The answers are the tools' own: wget fails
on an HTTP error, curl only with `-f`, curl's exit codes are curl's, and a
failed transfer, a body shorter than declared among them, leaves no file. A
shim interrupted removes its claim as it exits, and the download checks for
that once a second and stops; one killed outright leaves the download to
finish into a file nobody reads.

**A recursive grep is the host's too, and nothing else an agent runs is.**
Timed on the x86-64 emulator this app had before, over this repository (1,216
files, `lib/` 6 MB), before the host took it: busybox's `grep -rn` was 19 s
over `lib/` and 71 s over the whole tree, about 0.3 MB/s, since every line is
a musl `regexec` interpreted an instruction at a time. Everything else a
coding agent reaches for was already cheap: `ls`, `cat`, `head`, `wc` and a
one-file grep 15 to 200 ms, `find` 0.1 to 0.2 s, and git from `apk` 0.05 s
for `log` and `diff`, 0.5 s for `status`; `rg`, which Alpine does not ship,
0.9 s once installed. A request round trip is 0.1 to 0.15 s, the 100 ms poll
and the shim's sleeps, so for those the host would cost more than it saves,
and git's and rg's semantics are far too wide to mimic for under a second.
Through the host the two searches take 0.38 s and 0.59 s, byte for byte the
same output. On ios-linuxkit the guest's own search of `lib/` is 0.8 s.

`host_grep.dart` is a port of busybox 1.37's `grep_file` and
`recursive_action`: readdir's order (the guest's realfs reads the same
directory), a NUL ending a line as a newline does, `-A`/`-B`/`-C` with its
separator, `-c`/`-l`/`-L`/`-q`/`-m`/`-h`/`-H`, `-F` as strstr on the bytes.
A pattern is translated from POSIX BRE or ERE into a Dart regex only where
musl's TRE is certain to mean the same, and a line only answered where it is
certain to match the same: a translation refuses back references, `-o`,
`-f`, an anchor or a quantifier where TRE reads it as a literal, and `-w`
over anything but a literal (TRE's match is leftmost-longest); a line with
non-ASCII characters is refused for a class or `\w` unless each of them is
in a range musl surely leaves out (dashes, arrows, emoji); a line with an
invalid UTF-8 sequence, where regexec gives up at the first one it reads,
one character past the earliest match end, is answered only for a pattern
that looks at nothing past a match. A refusal anywhere in the walk, an error
grep would print, a symlink out of the mounts or a special file makes the
whole request fall back. 87 cases run against the guest's own grep, covering
all of these, gave the same bytes and exit code wherever the host answered.

The shim decides most of this before asking: only a grep with an `-r` or
`-R` and a directory among its arguments makes a request, since a request
costs a piped or one-file grep more than its search, and only where the
guest's grep is busybox's link — `apk add grep` is GNU's, whose output
differs. The system prompt says the rest (`IshShell.platformDescription`):
commands are emulated, so read files with the read tool, which never enters
the guest, and search with `grep -r`.

**Only a host-backed path can be the host's.** The host can write the
workspace at `/root` and the data directory at its own path; anything else
is the fakefs, whose files are SQLite rows the host must not touch. A
request with a path off those mounts, a form not taken (listing, members
named, `tar` from stdin or creating), an unzip that would replace a file
without `-o`, or an archive the host's disk does not have is answered "fall
back", and the shim runs the guest's own tool. So does a request nobody
takes within four seconds, which is a host not listening. The shims are
written afresh at each launch, so one a command overwrote is back next time.

**The mount table is only true where the bind landed**, and the bridge
cannot bind a workspace that does not exist: `/root` would stay the
fakefs's, and what the guest wrote there would not be the host's. A
project's workspace does not exist before its first chat — the Byte Repair
setup runs before any — so `IshWorker` makes it before every init.

A setup is held off screen as a turn is (see "Running off screen").

## Running off screen

iOS suspends an app seconds after it leaves the screen, and a turn is
minutes. `WorkHold` (`Runner/WorkHold.swift`) answers `agent_chat/background`
as Android's foreground services do: while a turn runs (`running`), a setup
installs (`settingUp`), a model downloads (`downloading`), a backup is written
or restored (`backingUp`), a CLI sign-in waits (`signingIn`) or a paired
device is connected with Keep connected off screen on (`syncing`), it holds a
`BGContinuedProcessingTask`, the one thing iOS lets user-started work keep
running on. One task for all of them, its subtitle naming each, since a
second task would be a second Live Activity. The prefill is not held: it is
MLX's, and off screen the GPU is refused. Nothing about the work moves; the
hold only buys the isolate the time.

**The task is submitted from the foreground or not at all.** A turn starts
from a tap, so that is free; a trigger's or a sync peer's turn that starts in
the background is refused and left as it was before, and so is a task the
system expired. Both are held again when the app next becomes active. It is
`.fail`, not queued: a queued task would say the work waits while it runs.

**A request that begins no task is made again**, every five seconds while the
app is in front and once more as it leaves. iOS refuses one under load, and
iOS 26's `submit` does not report every refusal.

**The task must report progress or it is expired as stalled**, and nothing
it holds knows its length: a turn, its sub-agents, a long command, a setup.
Dart already says exactly when work is held, so the progress is a native
heartbeat, a tick a second against a total kept a minute ahead, for as long as
the hold lasts. Not even a download's bar is real: its percent is reported
only as it moves, which on a slow link is minutes, so it is the subtitle's.
Counting the agent's steps was tried and left out what runs
longest between them (a command, a sub-agent, a setup).

**The system draws the task, and its stop is the only one.** iOS shows every
continued task as its own Live Activity with a stop button. The app does not
draw one of its own: a second activity next to it showed every turn twice. The
task's title and subtitle read as Android's notifications do ("Running 2
turns · Downloading Qwen3.5 4B (40%)"), worded in Swift since the port carries
counts and labels.

**The system's stop and its expiry are the same call.** Both run the task's
`expirationHandler`, and iOS does not say which one it was. Off screen, the
handler sends `stopRequested` for each held job that has a stop (turns,
download, sign-in, sync), the paths Android's buttons take, since the app is
suspended next and the work would be cut off anyway: a sync connection lasts
exactly as long as the activity. A backup has no stop and is left to finish.
In front, it drops the hold and leaves the work running, killable again, as
Android's `onTimeout` does; the jobs held then are not held again until the app
is next opened, or every progress report would bring the activity back, but a
job that starts later is.

The task asks for no GPU: background GPU wants the
`continued-processing.gpu` entitlement, so an MLX turn stops off screen:
`MlxChannel` cancels its generations as the app leaves, each ending in
`background` even if the app is back before it has unwound, and refuses a
reply, a load or a restore until it is back — a launch in the background
starts refused — rather than wait for the GPU to refuse the next command
buffer, which in a load ends the app. A remote provider's turn
is network and CPU, which the default covers. None of this answers on the
simulator as it does on a device; the recipe is a device: start a turn, lock
the phone, and watch it finish.

## The SwiftUI host

**The Runner is a SwiftUI app**, as Xcode's own template makes one:
`EntoliApp` (`AppDelegate.swift`) is the `@main` `App`, its `WindowGroup`
showing the Flutter view (`FlutterPane`) and its `.commands` the menu bar
(`AppCommands`, see "The menu bar"). The delegate, through
`@UIApplicationDelegateAdaptor`, is still a `FlutterAppDelegate` — `app_links`
and `record` hear the app's events through it — and owns the one
`FlutterEngine`, set up the first time anything asks for its view: the
plugins, every channel of the Runner's, and the notification delegate before
launch finishes. Scene URLs come to SwiftUI, so `.onOpenURL` and
`.onContinueUserActivity` hand them to the delegate for the plugins. There is
no storyboard and no scene delegate. The launch screen and the view's
background are `systemBackground`, so a dark device never flashes white.

The app is iOS 26 and macOS 15, the plugins' packages and the Runners'
targets alike — 26 for the continued-processing task (see "Running off
screen"). The Runner's targets say 26.0 outright rather than "the
recommended version": Flutter writes its generated plugin package's platform
from the targets', and the recommended one resolved to 15, which an iOS 26
package refuses.

## The menu bar

`entoli_menu`'s SwiftUI commands are the app's menus here as on macOS (see "The
menu bar" in `packages/entoli_app/lib/ui/AGENTS.md`): iPadOS draws them in its
menu bar, and each item's keys are a keyboard shortcut, so an iPhone with a
keyboard gets the same keys, the ⌘-hold sheet lists them, and Flutter's key
handler stands down for them.

The sidebar keeps its Profile, Marketplace and Settings here: the menu bar
hides until asked for, and is not there at all without a pointer.

## Shortcuts

The App Intents are `macos/Runner/EntoliIntents.swift`, compiled here too;
`AppDelegate` registers the bridge with the implicit engine. See "Shortcuts"
in `macos/AGENTS.md`. What differs here is time: an intent that launches the
app in the background has seconds before iOS suspends it, so a long turn
asked for with Wait for Reply is cut short unless the app is in front.
