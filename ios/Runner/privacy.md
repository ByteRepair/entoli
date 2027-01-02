# Privacy declarations

The Runner's privacy strings and manifest: the `Info.plist` usage descriptions
and what raises each, the Health entitlement and the required-reason APIs
`PrivacyInfo.xcprivacy` declares. See `AGENTS.md` for the Runner's other
subjects and `../AGENTS.md` for the iOS overview.

## Privacy declarations

App Store processing reads the binary, not the UI, so a key is owed for
whatever is linked, offered or not. `NSCameraUsageDescription` is the
prompt the pairing scanner and the composer's Camera raise, one string for
both, and would be owed even without them, since
`mobile_scanner` and WebRTC link `AVCaptureDevice`; an upload without it is
refused. `NSPhotoLibraryUsageDescription` is owed the same way, for
`image_picker`, though the composer's Image never raises it: PHPicker asked
without full metadata hands over only what was picked, with no prompt.
`NSLocalNetworkUsageDescription` is the wording of the prompt the first
local-network connection raises: the same-LAN pairing (`SignalingServer`
listens on `0.0.0.0` here too), sync over the LAN after it, or a provider the
user runs on their own network (an Ollama or LM Studio at a LAN address).
`NSLocationWhenInUseUsageDescription` is the prompt the Location integration
raises when the user switches it on (Settings > Integrations), and only then;
CoreLocation is `entoli_integrations`' and is not a required-reason API.
The other integrations' strings are the same kind, each raised only when its
switch is turned on: `NSCalendarsFullAccessUsageDescription` and
`NSRemindersFullAccessUsageDescription` for the calendar and its tasks,
`NSAlarmKitUsageDescription` for the clock, `NSAppleMusicUsageDescription` for
the music library, `NSHealthShareUsageDescription` and
`NSHealthUpdateUsageDescription` for Health, which also wants the
`com.apple.developer.healthkit` entitlement in `Runner.entitlements` (the App
ID needs the capability too). Mail and Messages are compose sheets and ask
nothing.

`Runner/PrivacyInfo.xcprivacy` declares the required-reason APIs the Runner
binary itself calls — the force-loaded iSH core above all — which the plugins'
and frameworks' own manifests do not cover: `stat`/`fstat`/`lstat`/`fstatat`
as file timestamps (C617.1, inside the container), `fstatfs`/`fstatvfs` as
disk space (85F4.1, the guest's `df`), and `mach_absolute_time` as boot time
(35F9.1, elapsed time). Its tracking and collected-data entries are empty
because `PRIVACY.md` says so, and they follow it rather than this file. A new native library or plugin wants its
undefined symbols checked against Apple's list (`nm -u` on the built
binary) and a reason added here for any new category. `sodium` (libsodium by
native assets) was checked this way: it adds `fstat`, already covered by
C617.1, and otherwise only libc memory, locking and randomness calls.
`tinyasr.framework` adds `fstat` too, beside `clock_gettime` and
`sysctlbyname`, neither on the list.
