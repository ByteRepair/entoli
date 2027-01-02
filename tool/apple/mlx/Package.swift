// swift-tools-version: 6.0
// EntoliMLX: mlx-swift-lm behind a small API — load, generate, save and
// restore a model's prompt state — built by build.sh into the XCFramework
// both Runners link. See "The MLX models" in ios/AGENTS.md.
import PackageDescription

let package = Package(
  name: "EntoliMLX",
  platforms: [.iOS("26.0"), .macOS(.v15)],
  products: [
    .library(name: "EntoliMLX", type: .dynamic, targets: ["EntoliMLX"]),
  ],
  dependencies: [
    // Exact pins, Package.resolved committed beside them: the macro these
    // carry is built with its validation skipped, so what runs is only ever
    // the code a person chose by bumping the number.
    .package(url: "https://github.com/ml-explore/mlx-swift-lm", exact: "3.33.0"),
    // The version mlx-swift-lm resolves to, named so its buffer cache can be
    // emptied when a model is let go.
    .package(url: "https://github.com/ml-explore/mlx-swift", exact: "0.33.1"),
    .package(url: "https://github.com/huggingface/swift-transformers", exact: "1.3.0"),
    // The speech models. v0.2.1 on wants swift-transformers 1.4 and
    // swift-huggingface 1.0, a bump of their own.
    .package(url: "https://github.com/Blaizzy/mlx-audio-swift", exact: "0.2.0"),
  ],
  targets: [
    .target(
      name: "EntoliMLX",
      dependencies: [
        .product(name: "MLX", package: "mlx-swift"),
        .product(name: "MLXLLM", package: "mlx-swift-lm"),
        .product(name: "MLXLMCommon", package: "mlx-swift-lm"),
        .product(name: "MLXHuggingFace", package: "mlx-swift-lm"),
        .product(name: "Tokenizers", package: "swift-transformers"),
        .product(name: "MLXAudioSTT", package: "mlx-audio-swift"),
        .product(name: "MLXAudioTTS", package: "mlx-audio-swift"),
      ],
      swiftSettings: [
        // A module interface that names nothing of MLX's, so the Runners
        // import this one module and none of the packages behind it.
        .unsafeFlags(["-enable-library-evolution", "-emit-module-interface"]),
        .swiftLanguageMode(.v5),
      ]),
  ]
)
