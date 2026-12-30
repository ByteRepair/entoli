# The app package

The app is the package `entoli_app`. The root package `agent_chat` holds only
what must be the app's own: `main.dart`, starting `EntoliApp`, and the platform
runners answering the `agent_chat/*` channels the Dart calls.

The app's id, `io.byterepair.entoli`, is `APP_ID`: a `--dart-define` that
`appId` (`brand.dart`) reads, and the same setting in
`ios/Flutter/AppId.xcconfig` and `macos/Runner/Configs/AppInfo.xcconfig`, which
must agree. It names the Apple
bundle ids, App Group and iCloud container, and the Linux keyring schema and
file-type entry; its last part, `appName`, names the desktop data and cache
directories.

The application id, `io.byterepair.entoli`, is the Android `applicationId` and
`namespace` and the Linux `APPLICATION_ID` — one string. Changing it changes
the app's identity to Android, free only before a release; that is why the
Kotlin package moved with it.

The About version (`assets/version.json`) is the root's, from the root
pubspec; the package's own assets are `packages/entoli_app/assets/…`.

In the notes, `main` is the app's composition: `AppSession.start` and
`AgentChatApp` in `app_root.dart`. A subclass of `EntoliApp` can bind its own
providers over the session's (`EntoliApp.overrides`), which every session it
starts takes, a restore's included.
