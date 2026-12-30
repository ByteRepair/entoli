# The Android tools

## Bundled tools

Bundled tools (Android's proot and llama.cpp):
`ANDROID_NDK_ROOT=$HOME/.android/ndk/<version>`
`tool/android/build.sh arm64-v8a`,
then `tool/android/stage.sh`. None is run by the app build; without them an
APK cannot run Linux or serve a model. The llama.cpp half needs cmake and
ninja (the `flutter-dev` toolbox) and builds arm64 only. `$HOME`, not `~`: a
tilde is not expanded by `env` or inside quotes, and the build fails on a
literal `~`.

## The NPU

The NPU needs Qualcomm's SDK: `tool/android/setup.sh` fetches it to
`tool/android/toolchains/` against a pinned SHA-256 for `build.sh` and CI.
Only the NPU is gated on it: the build always carries the CPU and Vulkan GPU
backends, so a device without the SDK still accelerates most phones, and
Settings reports no accelerator only with neither NPU nor Vulkan-1.1 — see
"What the NPU actually is" in `packages/entoli_app/lib/data/local/native.md`.
