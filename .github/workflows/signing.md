# Signing

**Signing material never enters the repository.** Four secrets —
`ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`,
`ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD` — are decoded into the
runner's temp directory, never the workspace. `build.gradle.kts` reads the
environment first and `android/key.properties` second, so a stray
properties file cannot change what CI signs with, and the password survives
the environment unaltered (`java.util.Properties` would read a backslash as
an escape). A fifth secret, `PLAY_SERVICE_ACCOUNT_JSON`, is the Play
service-account key; see "Google Play" in `publish-play.md`.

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
certificate and its key — see "The DMG" in `macos/AGENTS.md` for why it is
a stored file, who can create one and when it expires. Making one is Xcode >
Settings > Accounts > Manage Certificates, `+`, Developer ID Application;
a renewal is exported the same way:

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
