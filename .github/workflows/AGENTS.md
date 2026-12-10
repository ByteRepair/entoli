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

**The ipa job runs on the `xcode-27` image with Xcode 27.1 selected**, not
`macos-latest`: the FoundationModels API `AppleFmChannel.swift` gates with
`#available(iOS 27.0, *)` still has to exist in the SDK it compiles against,
and v6.0.0's archive failed on macos-26's Xcode 26.6 for want of it. The image
is a public preview; the job returns to `macos-latest` when that carries
Xcode 27.

**The ipa job is one runner where Android needed two.** The iSH core is a
minutes-long clang of one static library, not a toolchain with gigabytes of
its own, so `ios` checks the submodule out itself (recursive; `build.sh`'s
own init is the fallback for a bare checkout), brews LLVM and lld for the
guest's vdso, runs `tool/ios/ish/build.sh`, and then the app build. The
xcframework is cached on the submodule gitlink plus the two repo files under
it, so a release whose iSH pin has not moved restores it and skips the brew
and the compile. Signing is Xcode's automatic signing, and no certificate
or profile is stored anywhere: `flutter build ipa --no-codesign` archives
unsigned, then `xcodebuild -exportArchive -allowProvisioningUpdates` signs
the export with the App Store Connect API key, Apple handing back (or
creating) a cloud-managed distribution certificate and an App Store profile.
Unsigned is deliberate: an archive signed on a fresh runner would mint an
Apple Development certificate every run, and the team caps those. The cost
is the entitlements: the export re-signs with what the app is already signed
with, and an unsigned archive has nothing, so `Runner.entitlements` is put on
by an ad-hoc signature between the two (nested code first), and the job fails
if the exported ipa does not carry it. v8.1.1 shipped without it, which left
an iPhone at its default memory cap and offered no on-device model. The export options are
`tool/ios/ExportOptions.plist` — the file an upload from a Mac uses, so the
two cannot drift — with its `destination` switched from `upload` to
`export`, since here the ipa goes to disk and the `testflight` job uploads
it. The key is decoded into runner temp and dies with the runner. Empty signing
secrets fail the job on the first step, before the runner fetches anything —
the decode-before-build rule `android-build-setup` runs on, at its whole
width.

**The TestFlight upload is release.yml's `testflight` job, not the
build's.** Apple's upload-and-processing wall clock belongs beside Play's,
in parallel with the publish matrix rather than ahead of it. What it does
not buy is an early attach: `needs: build` is the whole called workflow, so
every publish still waits for its slowest job — the DMG's notarization
included. The job downloads the `ipa` artifact and uploads
it with `altool`, skipping with a notice when the API trio is absent and
saying so in the step summary as well as the log when a runner's Xcode has
stopped shipping altool. A bare dispatch of `release-build.yml` therefore
builds and uploads nothing to any store, matching its contract.

**The ipa declares itself exempt from export documentation, and that holds
only while France is out of the app's availability** — the condition is
App Store Connect's setting, not anything in the tree; see "Export
compliance" in `ios/AGENTS.md`. Nothing here can read that setting, so the
`testflight` job says it in the step summary of every upload instead, where
the person cutting the release reads it.

**Every job that touches Dart starts with `.github/actions/flutter-setup`**
— the SDK pin, packages and codegen. **The packages are `pubspec.lock`'s,
enforced** (`tool/prepare.sh` passes `--enforce-lockfile` where `CI` is set),
so a re-run builds what the first attempt did: before the lock was committed,
v6.0.0's macOS re-run resolved a `json_serializable` and a `source_helper`
published between attempts that did not compile together, and failed in
codegen. The generated sources are not
committed, so build_runner runs on every job; the action caches the asset
graph. The release workflows therefore need `tool/prepare.sh` in the
tagged tree: rebuilding an older release breaks if the script is renamed.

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
migration** named by that same version — see "Migrations" in the root
AGENTS.md. No CI check; the check is the PR adding one.

## Signing

**Signing material never enters the repository.** Four secrets —
`ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`,
`ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD` — are decoded into the
runner's temp directory, never the workspace. `build.gradle.kts` reads the
environment first and `android/key.properties` second, so a stray
properties file cannot change what CI signs with, and the password survives
the environment unaltered (`java.util.Properties` would read a backslash as
an escape). A fifth secret, `PLAY_SERVICE_ACCOUNT_JSON`, is the Play
service-account key; see "Google Play" below.

**Where nothing is configured the build falls back to the debug key, and
the checks are built around that.** Gradle generates a debug keystore on
any runner lacking one, so missing secrets still succeed and ship a bundle
nothing installs over at the next release. The run fails before it builds
if any secret is empty, and asserts on the signer after —
`keytool -printcert -jarfile`, the bundle being a signed jar, and
`CN=Android Debug` failing it. The signer's SHA-256 fingerprint goes in
the run summary, a change in it being the one thing a user cannot recover from.

**The keystore is the maintainer's, and nothing here can regenerate it.**
Android identifies an app by its signing key, so losing it ends the ability
to update Entoli for anyone who already has it. Making one, once:

```sh
keytool -genkey -v -keystore entoli.jks -keyalg RSA -keysize 4096 \
  -validity 10000 -alias entoli
base64 -w0 entoli.jks | gh secret set ANDROID_KEYSTORE_BASE64
gh secret set ANDROID_KEYSTORE_PASSWORD
gh secret set ANDROID_KEY_ALIAS
gh secret set ANDROID_KEY_PASSWORD
```

Apple's three are optional where the Android four are required:
`APPLE_API_ISSUER`, `APPLE_API_KEY_ID` and `APPLE_API_KEY_P8` (base64 of
the `.p8`) are one App Store Connect API key, which both signs the export in
`release-build.yml` and uploads in `release.yml`'s `testflight` job. The team
is not a secret: it is the project's `DEVELOPMENT_TEAM` and the `teamID` of
`tool/ios/ExportOptions.plist`, both committed. The same key notarizes the
DMG in the macos job. A dispatch of `release-build.yml` without them builds
everything but the ipa and the DMG; a release without them publishes
nothing, every platform or none. The key needs the **Admin** role: App Manager uploads but
cannot create the certificate or profile the export asks for. Nothing about
the ipa goes stale yearly — Apple renews the cloud-managed certificate and
regenerates the profile itself — and a leaked key is revoked in App Store
Connect and replaced by a new trio, nothing else changing.

The DMG's certificate is the exception: `MACOS_CERT_P12` (base64 of a
`.p12`) and `MACOS_CERT_PASSWORD` are the Developer ID Application
certificate and its key, a stored file because `flutter build macos` is not
an Xcode export and nothing in it asks Apple for one. Only the Account
Holder can create it — Xcode > Settings > Accounts > Manage Certificates,
`+`, Developer ID Application — and it expires on its own date, after which
a new one is made and exported the same way:

```sh
# Keychain Access > My Certificates > the Developer ID Application one >
# Export, as a .p12 with a password; then
base64 -i entoli.p12 | gh secret set MACOS_CERT_P12
gh secret set MACOS_CERT_PASSWORD
```

A DMG notarized before the expiry keeps opening after it.

`MACOS_PROFILE` is the Developer ID provisioning profile that permits the app
iCloud (see "The entitlements" in `macos/AGENTS.md`). It names the
certificate, so a new certificate wants a new profile. Make it at
developer.apple.com > Profiles > `+` > Developer ID, for the App ID
`io.byterepair.entoli` with its iCloud and Push Notifications on:

```sh
base64 -i entoli.provisionprofile | gh secret set MACOS_PROFILE
```

## The publisher

A job of its own, so the one holding the keystore never also holds
`contents: write`. It is a matrix over the files the version job named, one
run per binary: handed several subjects, `actions/attest-build-provenance`
mints one bundle naming all of them, and a bundle on the release should be
about the file it sits beside. Each run attests its file and attaches the
pair — the App Bundle included, so the same check covers both channels:

```sh
gh attestation verify entoli-x86_64.AppImage --repo ByteRepair/entoli
```

**A release publishes every platform or none.** `needs: build` is the
whole called workflow, so one failed build job skips the publish matrix,
`testflight` and `play` alike: nothing is attached and nothing reaches a
store until every build passes. The fix is the failed job's, then *Re-run
failed jobs*, which rebuilds only those and runs the publishers after.

**A job no runner took is re-run by `release-retry.yml`.** GitHub runs short of
macOS runners and cancels a job it could not place in 15 minutes, before any of
its steps; three in a row stopped v9.6.0's ipa, and every channel with it.

**A dispatch can leave platforms out.** Both workflows' dispatches take a
boolean per platform (`linux`, `ios`, `windows`, `android`, `macos`), on by
default; a release event has no inputs and builds all five. An unticked
platform's jobs are skipped, the version job drops its file from `assets` so
the publish matrix attaches only what was built, and `testflight` and `play`
run only with `ios` and `android`. "Every platform" above means every one
selected. A run with none selected fails in the version job.

**Every channel also waits on the release being published.** The `gate`
job runs after the builds and fails unless the tag's release exists and is
not a draft; the publish matrix, `testflight` and `play` all need it, so an
unpublished release ships to none of them rather than to some. It reads
with a `contents: read` token, to which a draft is a 404 — the same answer
as no release at all, and both mean the same thing here.

`fail-fast: false` on the matrix, since past the builds one entry failing
to attach should not cancel the others. `--clobber` is what makes
re-running safe. A re-run attests
and re-attaches files already built and checked rather than trusting a
rebuild to match. **A job that never checks out has no git remote** —
`gh release upload` reads the repository from it and dies with `not a git
repository` pointing at the runner — so the publisher names the repository
explicitly.

`workflow_dispatch` takes a tag and rebuilds an existing release rather
than making anyone recreate one: recreating changes its timestamp and
notifies every watcher a second time.

**Moving a released tag by force turns its release back into a draft.**
v6.0.0 was repointed at a fix with `git push --tags -f`, and GitHub left its
release a draft from that moment: the dispatched rebuild attached every asset
to it (the publisher's token can write drafts) while Play's read-only token
could not see it at all, so two channels shipped and one did not. The gate
now stops all three on a draft. After a repoint, publish the draft again —
which fires `release.yml` once more, a run to cancel when the dispatched
run's builds are already done — and re-run the failed jobs there.

## Google Play

`release.yml` calls `publish-play.yml` after the build, in parallel with
the publish matrix. The AppImage is installed as it is; the file sent to
Play is an input to something Google builds — the whole difference between
the channels.

**Play App Signing holds the project's own keystore, not a Google-generated
key, and that is what keeps the two channels interchangeable.** A
Google-generated key would carry a different signature than every APK
released so far and refuse to install over one, so moving either way would
start with uninstalling and losing chats, settings and workspace.
Uploading the project's key makes a move either way an ordinary update.
**A one-time, irreversible choice made when the app was created.**

**The first upload cannot come from here.** The Play Developer API refuses
to create an app's first release; a bundle goes up through the Console by
hand once, after which this workflow owns every release. No workflow can
detect and explain that state: it surfaces as an API error on a run that
otherwise looks correct.

Before the job works at all, none of it lives in this repository:

- a **service account** in a Cloud project with a JSON key, linked to the
  developer account by the grant below — and **Google Play Android
  Developer API** enabled on the project, if an upload says otherwise
- invited under the Play Console's **Users and permissions** with **Release
  apps to testing tracks** and, once production unlocks, **Release to
  production, exclude devices, and use Play App Signing** — both app-level,
  granted on Entoli. **Manage store presence** is not needed; release notes
  ride with the release
- the key stored as the repository secret **`PLAY_SERVICE_ACCOUNT_JSON`**;
  the job fails on an empty secret before downloading anything

That key is the one credential here that is cheap to lose: delete it in the
Cloud console and issue a new one in a minute. Rotate freely, on any doubt.

**Release notes are the GitHub release body, or nothing.** Play caps them
at 500 characters and rejects the upload rather than truncating, so a body
over the cap is dropped with a warning instead of cut. Only
`whatsnew-en-US` is written, the release body being English; a Greek
listing keeps what the Console holds. A release this job cannot read — a
draft, invisible to its read-only token, which the gate should already have
stopped — is uploaded without notes and a warning, not failed: the bundle is
what the job is for.

A rejected upload is usually Console state no workflow can supply — the
data safety form, the content rating, a reachable privacy policy, the
target API level and the declarations tied to specific permissions —
which expires or tightens on Google's schedule rather than a release's.

**Production is locked, so releases go to Alpha.** A developer account
opened after 13 November 2023 needs a closed test with at least twelve
testers opted in for fourteen continuous days before production unlocks;
internal and open testing do not count, and a tester who opts out and back
in resets their clock, so everyone has to be in on the same day.
`publish-play.yml` therefore names `alpha`, the closed track Play creates
with the app, and **`TRACK` and `STATUS` move together** back to
`production` and `${{ inputs.publish && 'completed' || 'draft' }}` in one
edit when Play unlocks it; `publish` is inert until then.

### The application id cannot be a job output

`release-build.yml`'s AAB job parses the id out of Gradle and writes
`dist/package.txt` into the `aab` artifact, and `publish-play.yml` reads it
back. The long way round, because **GitHub drops a job output whose value
contains a registered secret's value** — the signing key alias is a
substring of `io.byterepair.entoli`, so the output would arrive at the
publisher empty and Play would reject an upload naming no package, which
reads as a Play misconfiguration. The only sign is one annotation on the
build job, `Skip output 'package' since it may contain secret`. Nothing
leaked: the masking was working, the alias being a poor secret — a
substring of an id public in Gradle and in every release.

The check applies to outputs crossing a job boundary, not to files, and not
to a step output inside a job where the secret is not in scope, so the id
survives the artifact and the publisher, which references none of the
`ANDROID_*` secrets. Parsing stays in the job that checks out and builds,
so the id uploaded under cannot drift from the id built with.

## The share viewer

`share-viewer.yml` builds `packages/entoli_share_viewer` and deploys it to
GitHub Pages at `share.entoli.byterepair.io`, on every published release and
by hand. Per release because the viewer is what migrates a link: the newest
build reads every older one. An Actions deploy serves the files as they are,
with no Jekyll, so `.well-known/` arrives whole; the site is the build plus the
two association files the phones verify their claim on the host against:

- `.well-known/apple-app-site-association`, from the viewer's `web/`: the
  root with a fragment, for team `F9K3SJ2FD4`.
- `.well-known/assetlinks.json`, written by the job from the
  `ANDROID_SIGNING_SHA256` repository variable: the SHA-256 of Play's
  app-signing certificate (Play Console > App integrity), not the upload key
  the build signs with, since Play re-signs what it ships. Unset, the job
  warns and Android opens links in the browser.

Setup, once: a `CNAME` record at the DNS host (Epik) from
`share.entoli.byterepair.io` to `byterepair.github.io.`; Pages on with GitHub
Actions as its source (`gh api -X POST repos/ByteRepair/entoli/pages -f
build_type=workflow`); the custom domain set on Pages, since an Actions deploy
ignores a `CNAME` file (`gh api -X PUT repos/ByteRepair/entoli/pages -f
cname=share.entoli.byterepair.io`); `byterepair.io` verified for the
organization, its `_github-pages-challenge-ByteRepair` TXT record at Epik, so no
other account can serve Pages under it; Enforce HTTPS once the certificate is
issued; and the variable (`gh variable set ANDROID_SIGNING_SHA256`). Pages
serves the extensionless association file as `application/octet-stream`
rather than the
`application/json` Apple asks for; where iOS will not take it, the host needs
a proxy in front that sets the type.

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
ones; the bundled tools, the Linux model server and the macOS SDK come from
dispatches of `debug-build.yml` or `release-build.yml` on master, and the
Windows SDK and the iSH xcframework from a `release-build.yml` dispatch
alone — which is the way to warm them before a release that moved their
inputs.

The EntoliMLX framework warms itself: `mlx-cache.yml` builds both slices on
a master push that touches `tool/apple/mlx/` or `apple-setup`, through
`apple-setup` itself (`flutter: false`, since nothing of Flutter's is
needed), so its key is the release's by construction. Without it every
release built MLX from scratch, five minutes a slice, and a package that
stopped building was found on the tag. It is not part of CI: a macOS runner
on every PR is too much to pay for a framework most PRs never touch.

## A closed PR's run

**Closing or merging a PR cancels its CI run.** `ci.yml` takes the
`closed` event too, for that alone: the run it starts lands in the PR's
concurrency group (`github.ref`, `refs/pull/<n>/merge`, whether the PR was
merged or not), which cancels the one in progress, and then its jobs skip.
Listing `closed` means listing the three defaults beside it, since naming
any type replaces them. A merge still gets its own run on master, a push
in a group of its own.
