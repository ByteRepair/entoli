# Opening a link

`PlatformLinkOpener` is here rather than under `core/platform/` because it is a
page, not a port. What it dispatches on is the platform, which is what filed it
there to begin with, but two of its three answers are a `Navigator.push` of a
web view's page — it takes a `BuildContext`, builds `Scaffold`s and
`AppBar`s, and reaches the shared `copyToClipboard` the rest of the UI uses.
Under `core/` that last one was the only import in the tree pointing from
`core/` back into `ui/`, which is the direction that says a file is on the wrong
side of a line.

What stayed behind is what genuinely is a port: the artifact server under
`core/platform/`, the app-wide loopback server both desktop and the phones
open artifacts from. Desktop opens the same HTTP URL in the system browser and
the phones open it in the in-app web view; the server injects the base
stylesheet and live-reload script when it serves the entry file (see
"Artifacts" in `packages/entoli_core/lib/agent/AGENTS.md`). iOS takes a suspended app's
listening socket and the server's stream never says so (dart-lang/sdk#63168),
so the server is probed and bound again on its port, where nothing answers,
before each artifact opens and on each resume: an artifact served by a dead
listener was a blank white page. The `LinkOpener`
interface is the core's (`model/link_opener.dart`), which is what lets `main`
inject it and the tests fake it.

The web view itself is the plugin, so it is `entoli_webview`'s: the core's
`WebView` (`view/web_view.dart`) is handed to the opener in `main` beside the
launcher, and the opener's two pages — a link's and an artifact's — ask it for
the view (see `packages/entoli_webview/lib/AGENTS.md`).

Every route out of the app goes through the `LinkLauncher` it is handed —
the external app a scheme belongs to, or the system's in-app browser for a
sign-in page on the phones — which `main` binds to `entoli_links`' plugin
(see `packages/entoli_links/lib/AGENTS.md`). The opener decides which route
and refuses what is not a web, mail or phone link; the launcher only hands
the URL over.

Last, the opener is handed the `SyncHub`, in `main` beside the rest and null
in tests: a chat being mirrored has no artifact
directory here, so its artifacts come down as one zip (see "Artifacts" in
`packages/entoli_core/lib/agent/AGENTS.md`) and are mounted on the artifact
server from a temp directory. The
staging itself is the `RemoteArtifacts` port, not opener code — the opener
asks it where the artifact landed and says the device-away line where the
answer is null. `MirroredArtifacts` runs the fetch and mount in order with a
republish refresh, so a republish at the chat's home device replaces the
mounted copy and an open viewer reloads. The null is also the shape of "no
sync running", which is what keeps every sync-unaware caller on the local
paths unchanged.
