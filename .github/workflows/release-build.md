# The jobs

**The ipa job runs on the `xcode-27` image with Xcode 27.1 selected**, not
`macos-latest`: the FoundationModels API `AppleFmChannel.swift` gates with
`#available(iOS 27.0, *)` still has to exist in the SDK it compiles against,
and v6.0.0's archive failed on macos-26's Xcode 26.6 for want of it. The image
is a public preview; the job returns to `macos-latest` when that carries
Xcode 27.

**`testflight` runs on `xcode-27` too, for capacity rather than the SDK**:
v9.14.0's upload sat queued on `macos-latest`'s arm pool for two hours with no
runner to give it, while both build jobs had allocated on `xcode-27` and run.
The upload needs only a Mac with `altool`.

**The ipa job is one runner where Android needed two.** The iSH core is a
minutes-long clang of one static library, not a toolchain with gigabytes of
its own, so `ios` checks the submodule out itself (recursive; `build.sh`'s
own init is the fallback for a bare checkout), brews LLVM and lld for the
guest's vdso, runs `tool/ios/ish/build.sh`, and then the app build. The
xcframework is cached on the submodule gitlink plus the three repo files
beside it (`build.sh`, `ish_bridge.c`, `ish_bridge.h`), so a release whose
iSH pin has not moved restores it and skips the brew and the compile. Signing
is Xcode's automatic signing, and no certificate or profile is stored
anywhere: `flutter build ipa --no-codesign` archives unsigned, then
`xcodebuild -exportArchive -allowProvisioningUpdates` signs the export with
the App Store Connect API key, Apple handing back (or creating) a
cloud-managed distribution certificate and an App Store profile. Unsigned is
deliberate: an archive signed on a fresh runner would mint an Apple
Development certificate every run, and the team caps those. The cost is the
entitlements: the export re-signs with what the app is already signed with,
and an unsigned archive has nothing, so `Runner.entitlements` and
`WorkspaceProvider.entitlements` are put on by an ad-hoc signature between
the two (nested code first), and the job fails if the exported ipa does not
carry them. v8.1.1 shipped without it, which left an iPhone at its default
memory cap and offered no on-device model. The export options are
`tool/ios/ExportOptions.plist` — the file an upload from a Mac uses, so the
two cannot drift — with its `destination` switched from `upload` to
`export`, since here the ipa goes to disk and the `testflight` job uploads
it. The key is decoded into runner temp and dies with the runner. Empty
signing secrets fail the job on the first step, before the runner fetches
anything — the decode-before-build rule `android-build-setup` runs on, at
its whole width.

**The TestFlight upload is release.yml's `testflight` job, not the build's.**
Apple's upload-and-processing wall clock belongs beside Play's, in parallel
with the publish matrix rather than ahead of it. What it does not buy is an
early attach: `needs: build` is the whole called workflow, so every publish
still waits for its slowest job — the DMG's notarization included. The job
downloads the `ipa` artifact and uploads it with `altool`, skipping with a
notice when the API trio is absent and saying so in the step summary as well
as the log when a runner's Xcode has stopped shipping altool. A bare dispatch
of `release-build.yml` therefore builds and uploads nothing to any store,
matching its contract.

**The ipa declares itself exempt from export documentation, and that holds
only while France is out of the app's availability** — the condition is
App Store Connect's setting, not anything in the tree; see "Export
compliance" in `ios/AGENTS.md`. Nothing here can read that setting, so the
`testflight` job says it in the step summary of every upload instead, where
the person cutting the release reads it.
