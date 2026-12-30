# Building TinyASR

`build.sh <target>...` builds TinyASR's C API as a shared library and stages it
in `build/tinyasr/<target>/`, where each platform's build picks it up:
`linux/` and `windows/CMakeLists.txt` install the stage beside the other
libraries, `tool/macos/embed-tinyasr.sh` (a Runner build phase) copies it into
`Contents/Frameworks` and signs it, and Android's `bundled-tools` action stages
it into `tool/android/dist/<abi>/` for the APK. A build without the stage still
builds; the app then hides the TinyASR packs.

- **Pinned in `versions.sh`**: the upstream commit, the Rust toolchain, the
  Android API and the macOS deployment target. The commit moves with the
  catalog's HuggingFace revision and `TinyAsrLibrary.apiVersion`.
- **A blobless sparse clone.** Upstream carries every pack, about 2 GB; the
  build needs `Cargo.toml`, `LICENSE`, `src/` and `include/`.
- **`cargo rustc --crate-type cdylib`**: upstream builds a staticlib alone. No
  `--locked`: it has no dependencies and commits no `Cargo.lock`.
- Per target: the NDK's clang as linker and 16 KB pages on Android, an
  `@rpath` install name on macOS, the CRT linked statically on Windows.

CI: `.github/actions/tinyasr` runs this with a cache keyed on both files;
`ci.yml`'s `tinyasr` job builds Linux and loads a real pack through the
binding's test. No Rust toolchain is assumed locally; `rustup` installs the
pinned one.
