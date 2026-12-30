# shellcheck shell=bash
# What tool/tinyasr/build.sh builds. Upstream tags no releases, so the commit
# is the pin, and git checks the content against it. The catalog's packs are
# pinned to the Hugging Face revision of the same release
# (`packages/entoli_core/lib/model/voice_model.dart`), and the API version the
# binding accepts (`TinyAsrLibrary.apiVersion`) is this commit's.

TINYASR_REPO=https://github.com/dkaraush/tinyasr.git
TINYASR_COMMIT=c2e03f26442ab2e4b9e14c3919a85eede2f86d84

# Edition 2024 wants 1.85 or later; pinned so a cache key means one compiler.
RUST_TOOLCHAIN=1.101.0

# Android's floor, as tool/android/build.sh builds for.
ANDROID_API=26

# The app's own deployment target.
MACOSX_DEPLOYMENT_TARGET=15.0
