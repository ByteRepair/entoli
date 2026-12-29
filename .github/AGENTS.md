# GitHub

The workflows are in `workflows/`, each with a sidecar note beside it where
its own mechanics run long, and the composites they share are in `actions/`.
Releasing — the pipeline, what it attaches and where — is in
`workflows/AGENTS.md`.

## The composites

The setup the Android build jobs share — keystore decode (release only),
Java 17, Flutter, the tools download and staging — is one composite,
`.github/actions/android-build-setup`, gated by a `release` boolean; debug
passes `false` and skips the keystore. The decode runs before the SDK
installs, so a missing one fails in seconds rather than after a toolchain
download. It also rewrites the workstation JVM figures in
`android/gradle.properties` (`-Xmx8G`, `-XX:MaxMetaspaceSize=4G`) down to
4G/1G: a JVM grown past what a hosted runner has left does not fail the
build, it loses the runner mid-build — the v2.2.0 App Bundle job died at 58
minutes, no logs.

**The aab job deletes every NDK the image preinstalled but its own.** The
image ships NDKs under `$ANDROID_HOME/ndk` that `ndkVersion` does not name
— the build's pin comes from Flutter, not the image — and three of them
(~7 GB) beside the one Gradle installs left the v4.6.0 build dead inside
`signReleaseBundle` with 82 MB free: bundletool's "Location not within
channel boundaries", a disk-full error wearing a password. On 26.04 the
image's set is exactly the pinned Flutter's NDK and there is nothing to delete.
The number is stated in `android-build-setup` rather than read from
Flutter, so a stale pin's worst effect is an NDK left behind.

**`LLAMA_OPENSSL` is pinned OFF, in both builds.** The option defaults ON,
and where libssl3's dev files are present — the ubuntu runner, most
desktops — cpp-httplib links `libssl.so.3` into the server, which the
staging check refuses: the bundle ships what the app owns plus the
libc-family names, and a distro's SSL is neither. The pin makes a statement
of what was once an accident, so a future NDK that ships OpenSSL fails at
staging rather than on a phone.

## Flutter setup

**Every job that touches Dart starts with `.github/actions/flutter-setup`**
— the SDK pin, packages and codegen (see "Development" in the root
`AGENTS.md`).
**The packages are `pubspec.lock`'s, enforced** (`--enforce-lockfile` where
`CI` is set), so a re-run builds what the first attempt did: before the lock
was committed, v6.0.0's macOS re-run resolved a `json_serializable` and a
`source_helper` published between attempts that did not compile together, and
failed in codegen. Codegen runs on every job, and the action caches the asset
graph. The release workflows therefore need `tool/prepare.sh` in the
tagged tree: rebuilding an older release breaks if the script is renamed.

## A closed PR's run

**Closing or merging a PR cancels its CI run.** `ci.yml` takes the
`closed` event too, for that alone: the run it starts lands in the PR's
concurrency group (`github.ref`, `refs/pull/<n>/merge`, whether the PR was
merged or not), which cancels the one in progress, and then its jobs skip.
Listing `closed` means listing the three defaults beside it, since naming
any type replaces them. A merge still gets its own run on master, a push
in a group of its own.
