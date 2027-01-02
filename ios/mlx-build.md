# The build

How `EntoliMLX` is built and reaches the Runners, its pins and the
deployment targets. See `mlx.md` for MLX's catalog, runtime, channel,
conversation cache and budget.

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

It pins mlx-swift-lm 3.33.0 (`MLXLLM` — which
registers the architectures; without it a load fails with
`noModelFactoryAvailable` — `MLXLMCommon` and `MLXHuggingFace`), mlx-swift
0.33.1 (named so its buffer cache can be emptied when a model is let go),
swift-transformers 1.3.0 (`Tokenizers`, which the tokenizer macro expands
to) and mlx-audio-swift 0.2.0 (`MLXAudioSTT`, `MLXAudioTTS`: the voice
models, `MlxSpeech`). Blaizzy's repository, not the Neywa-Labs fork its
README names. Every mlx-audio-swift release needs mlx-swift 0.33, which is
what moved mlx-swift-lm; 0.2.1 on also want swift-transformers 1.4 and
swift-huggingface 1.0, a bump of their own. It needs Xcode 27 with the Metal Toolchain component
(`xcodebuild -downloadComponent MetalToolchain`): with an older SDK the
adapter compiles out, so `EntoliMLX` is an `#error` there rather than an
empty framework that silently hides the MLX section — and both release jobs
run on the `xcode-27` image. The deployment targets are
the app's, iOS 26 and macOS 15, above the package's own floor of 17 and 14. The simulator is built arm64 alone (`ios/Flutter/Mlx.xcconfig`):
Flutter's simulator build adds x86_64, where the import has no module, and
Xcode 27 runs on no Intel Mac to want one. The macOS Runner compiles `AppleFmChannel.swift`, `MlxChannel.swift` and
`GenerationChannel.swift` by reference, the
way iOS compiles `RemindersShared.swift`.

Still owed: the licences MLX, swift-transformers, mlx-audio-swift (MIT) and
zstd (BSD) ship, on the About page.
