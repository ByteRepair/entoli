# Fetching TinyASR

`fetch.sh <target>...` downloads TinyASR's shared library from the latest
release of our fork, `ByteRepair/tinyasr`, and stages it in
`build/tinyasr/<target>/`, where each platform's build picks it up:
`linux/` and `windows/CMakeLists.txt` install the stage beside the other
libraries, `tool/macos/embed-tinyasr.sh` (a Runner build phase) copies it into
`Contents/Frameworks` and signs it, and Android's `bundled-tools` action stages
it into `tool/android/dist/<abi>/` for the APK. A build without the stage still
builds; the app then hides the TinyASR packs.

- **Built in the fork, not here.** Upstream publishes no binaries. The fork's
  `Release` workflow (dispatched by hand) builds every target with
  `.github/build.sh` and tags the release `api<version>-<commit>`: NEON on
  armv7, 16 KB pages on Android, an `@rpath` install name on macOS, the CRT
  linked statically on Windows. To take a newer upstream, sync the fork and
  dispatch it.
- **The latest `api<TinyAsrLibrary.apiVersion>-*` release, unless
  `TINYASR_RELEASE` names a tag.** A release of a newer API is skipped until
  the binding moves to it. The catalog's HuggingFace revision must be packs of
  that version; `ci.yml`'s `tinyasr` job loads a real pack through the binding.
- Wants `gh`, signed in or given `GH_TOKEN`; `.github/actions/tinyasr` passes
  the job's token.
