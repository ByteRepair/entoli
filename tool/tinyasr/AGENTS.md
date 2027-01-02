# Fetching TinyASR

`fetch.sh <target>...` downloads TinyASR's shared library from the release
of our fork, `ByteRepair/tinyasr`, that `versions.sh` pins, and stages it in
`build/tinyasr/<target>/`, where each platform's build picks it up:
`linux/` and `windows/CMakeLists.txt` install the stage beside the other
libraries, `tool/macos/embed-tinyasr.sh` (a Runner build phase) copies it into
`Contents/Frameworks` and signs it, `tool/ios/embed-tinyasr.sh` does the same
with the iOS slice of `tinyasr.xcframework` (the App Store takes a dynamic
library only inside a framework, so `BundledLibrary`'s `ios` path is
`tinyasr.framework/tinyasr`), and Android's `bundled-tools` action stages
it into `tool/android/dist/<abi>/` for the APK. A build without the stage still
builds; the app then hides the TinyASR packs. Locally, `fetch.sh ios` before a
`flutter build ios` is what gets the packs on an iPhone.

- **Built in the fork, not here.** Upstream publishes no binaries. The fork's
  `Release` workflow (dispatched by hand) builds every target with
  `.github/build.sh` and tags the release `api<version>-<commit>`: NEON on
  armv7, 16 KB pages on Android, an `@rpath` install name on macOS and iOS,
  iOS's device and arm64 simulator slices as one zipped xcframework, the CRT
  linked statically on Windows. To take a newer upstream, sync the fork and
  dispatch it.
- **Pinned, with a sha256 per target.** Downloaded through `tool/fetch.sh`, the
  repo's one fetch-and-verify primitive, so a cut-off or swapped library never
  reaches a build. Bumping is `versions.sh` alone; the tag's API must equal
  `TinyAsrLibrary.apiVersion`, and the catalog's HuggingFace revision must be
  packs of that version. `ci.yml`'s `tinyasr` job loads a real pack through the
  binding.
