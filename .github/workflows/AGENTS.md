# Releasing

A release event starts `release.yml`, which attaches the binaries and
uploads the App Bundle to Google Play. It checks the tag against pubspec
first, so a version disagreement stops it before anything is attached.

Three files are attached, each with a provenance attestation beside it
(`<file>.sigstore.json`), named after the app and not the package or the
version (a person is what downloads them, and the tag is where a version
lives), so the same names serve every release:

- `entoli.aab`, signed, for Google Play — an input to Play, which resigns
  it into per-device APKs of its own
- `entoli-x86_64.AppImage`
- `entoli-arm64.dmg`, for Apple silicon, signed with the Developer ID Application
  certificate (`MACOS_CERT_P12` and `MACOS_CERT_PASSWORD`, a base64 `.p12`
  and its password) and notarized with the App Store Connect API key the ipa
  is signed with, the ticket stapled into the image — see "The DMG" in
  `macos/AGENTS.md`

A fourth, `entoli-installer.msi`, attaches the same way: the version job's
`assets` list carries it and the publish matrix uploads every entry alike;
see `windows/AGENTS.md`.

A fifth, `entoli.ipa`, attaches the same way and is also the file that went
up to TestFlight; the store redistributes what Apple resigns, so the
attestation is about the build as uploaded rather than the artifact users
get.

**There is no release APK.** Play is the Android channel a release serves;
Google builds the per-device APKs from the bundle itself, and anyone who
wants a hand install builds one with `flutter build apk`, locally or
through `debug-build.yml`'s dispatch. **`release.yml` builds none of the
assets.** The builds are `release-build.yml`'s, which it calls with the tag
and which is dispatchable on its own, so whether a tag builds can be found
out without publishing a release to ask. The two Linux builds share the
composite `.github/actions/linux-appimage` and differ in the mode they pass
it; the ten signing secrets are named at the call site rather than
`inherit`ed, three jobs signing.

## The jobs

**They are split in two wherever a second toolchain would leave one runner
without the disk or the minutes for the app build.** `android-tools`
fetches the 660 MiB Hexagon SDK and cross-compiles proot and llama.cpp,
uploads the stripped `dist/` as an artifact, and touches no Dart; the `aab`
job downloads it onto a fresh runner with the disk free for Gradle and pays
the Gradle setup — wrapper, plugins, SDK components — inline. So on the
desktop: `llama-linux` builds the model server
(`.github/actions/linux-llama`, over `tool/linux/build-llama.sh`), and
`linux` downloads the stage before `flutter build linux` (in
`linux-appimage`, so debug and release share the check), so the bundle
carries the server whole or not at all — the check between download and
build is what says which. The stage crosses as a tar: `upload-artifact`
drops the exec bit and the soname symlinks. The caches live on the native jobs, whose only
other content is two apt packages, so a miss costs the native build alone;
the app jobs carry no llama cache.

The composites' own setup — `android-build-setup` and the `bundled-tools`
and `linux-llama` builds — and the `flutter-setup` every Dart job starts with
are in `../AGENTS.md`.

See `release-build.md` — the `xcode-27` runner the `ipa` and `testflight`
jobs take, the ipa's iSH core, signing and entitlements, the TestFlight
upload, and the export-compliance reminder.

## The version

**The version is `pubspec.yaml`'s `version:` and nothing else**, resolved
in a job of its own before either build: a tag disagreeing with pubspec
would ship a binary reporting a version nobody released, and failing there
costs seconds rather than two toolchain installs.

The file names are composed in that job — none carries the version, as one
name is one file on every release, the tag saying the version — and are
published as outputs, because the publisher names the file it uploads from
a different job than the one that built it, and an attestation records its
subject by name.

**The Android version code is derived from the version rather than
stored**, as `major * 10000 + minor * 100 + patch` (1.0.0 is 10000, 1.2.3
is 10203); the AppImage and the ipa get the same code. The Windows build
gets 0: its build number is FILEVERSION's last field, 16 bits, which the
code overflows from 6.56. Pubspec carries no `+build`
suffix: a second number to bump is a second number to forget, and
forgetting it is a release that will not install over the one before.
**Minor and patch must stay below 100** — 1.0.100 and 1.1.0 would compute
the same code — and the workflow fails rather than shipping the collision.
The debug builds are a separate application id (`.debug`), so the run
numbers `debug-build.yml` gives them are never compared against these.

**A release that moves anything under the data directory needs a
migration** named by that same version — see "Migrations" in
`packages/entoli_core/lib/model/AGENTS.md`. No CI check; the check is the PR
adding one.

## Signing

See `signing.md` — the Android keystore and its secrets, the App Store
Connect API key, the Developer ID certificate and profile, and what each one
is for. Read it when cutting a release or changing a signing secret.

## The publisher

See `release.md` — the publisher job and its attestations, the gate every
channel waits on, the per-platform dispatch inputs, and what a force-moved
tag does to a release. Read it when changing how a release is attached or
re-run.

## Google Play

See `publish-play.md` — Play App Signing's key, the service account and its
permissions, the closed testing track, release notes, and why the
application id crosses as a file. Read it when changing the Play upload or
its Console setup.

## The share viewer

See `share-viewer.md` — the viewer's deploy to GitHub Pages, the two
association files, and the setup done once at the host. Read it when
changing `share-viewer.yml`, the Pages host or the association files.

## Caches

**Nothing is saved from a tag run.** A cache is scoped to the ref that wrote
it, and a run reads only its own ref's and the default branch's — so what a
release writes under `refs/tags/vX.Y.Z` no later run can ever read. Before
this rule every release saved the 1.8 GB Windows SDK and its pub cache there,
minutes of post-step on a 2x runner, and the dead tag caches filled the
repository's 10 GB until master's own were evicted. Every cache is therefore
an `actions/cache/restore` and a separate `actions/cache/save` gated on
`github.ref_type != 'tag'` — `flutter-setup` drives `subosito/flutter-action`
as a dry run for its keys to do the same for the SDK. The pub and codegen
caches are keyed on `pubspec.lock`.

A tag run restores from master, so a cache only helps a release once
something on master has written it. CI writes the Linux Flutter and codegen
ones, and the Windows SDK whenever a master push reaches `windows-sandbox`;
the bundled tools, the Linux model server and the macOS SDK come from
dispatches of `debug-build.yml` or `release-build.yml` on master, and the
iSH xcframework and the macOS and Windows TinyASR from a `release-build.yml`
dispatch alone — which is the way
to warm them before a release that moved their inputs.

The EntoliMLX framework warms itself: `mlx-cache.yml` builds both slices on
a master push that touches `tool/apple/mlx/` or `apple-setup`, through
`apple-setup` itself (`flutter: false`, since nothing of Flutter's is
needed), so its key is the release's by construction. Without it every
release built MLX from scratch, five minutes a slice, and a package that
stopped building was found on the tag. It is not part of CI: a macOS runner
on every PR is too much to pay for a framework most PRs never touch.

## A closed PR's run

See `../AGENTS.md` — `ci.yml` takes the `closed` event and cancels the PR's
run.
