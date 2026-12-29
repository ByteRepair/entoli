# The agent's browser

`entoli_browser` is the browser the `browser_*` tools drive: `DesktopBrowser`
on the desktops, `WebViewBrowser` on the phones, behind the core's
`AgentBrowser` (`model/agent_browser.dart`) over the Chrome DevTools Protocol
(`cdp.dart`). Both share `CdpBrowser` and the `_CdpTab` the tab code runs
through; what differs is what the browser is and how long it lives.
`DesktopBrowser` launches a Chromium-family executable, or the Helium it
downloads (`helium.dart`); `WebViewBrowser` connects to the app's own
WebViews, and on iOS `webkit_connection.dart` stands in for the protocol over
WKWebViews. `entoli_browser.dart` is the entry point; the app builds the
driver in `createAgentBrowser`
(`packages/entoli_app/lib/core/platform/host.dart`) and `main` hands the same
instance to the backend and to `agentBrowserProvider`. The native halves,
`BrowserChannel.kt` and `BrowserChannel.swift`, stay in the Runners, behind
the `agent_chat/browser` method channel.

What the tools offer, how they are gated, signing in and the notes the agent is
told are "The browser" in `packages/entoli_core/lib/agent/tools/browser.md`; the chat's
card is "The agent's browser, on screen" in
`packages/entoli_app/lib/ui/chat/widgets/AGENTS.md`.

## On the desktops

See `desktops.md` — Helium and its download, the launch and its environment,
the tab's lifecycle and the awake clock, recovering a dropped connection,
hiding it, the view, input and passkeys. Read it when changing the desktop
driver.

## On Android

There is no browser to launch, so the browser is the app's own WebView (the
same Chromium), one per chat, made by `BrowserChannel.kt`. With debugging on,
WebView serves the protocol on the abstract socket
`@webview_devtools_remote_<pid>`, which Chromium lets the app's own user
connect to. `WebViewBrowser` connects there rather than launching, and the
rest of the tab code is unchanged, trusted `Input.dispatchMouseEvent` clicks
included. It keeps its own single idle close; the per-tab, awake-clock,
reconnect and restore policy is `DesktopBrowser`'s, since a phone has no
process to launch or relaunch. Debugging is on only while the
browser runs, since adb's shell can reach the socket too. The protocol cannot
create a WebView (`Target.createTarget` fails), so the channel makes one on
`about:blank?entoli=<chat>` and the tab finds its target by that address.

**The WebViews live on a private `VirtualDisplay`**, in a `Presentation`
whose frames go into an `ImageReader` that throws them away. A WebView whose
window is not visible stops answering clicks as well as screenshots, and the
activity's window is not visible while a turn runs with the app in the
background or the screen off. The display is the app's own and needs no
permission. All of this was checked on an emulator: clicks, screenshots and
the screencast with the app backgrounded and with the screen off.

`AgentBrowser.inApp` is what the UI reads, not the platform: Settings > Agent
Browser is then a switch, **on by default**: unset and `webViewBrowserId` are
on, `browserOffId` is what turning it off writes, and any other value, a
desktop's path from a restored backup, is off. Off has to be written because
unset is on — the desktops' the other way round, where Helium's setup step
is what turns theirs on. There is no window toggle and no Helium, and the
chat's browser card, the user's view of the page,
draws no "Open in a window". What it lacks: downloads (a WebView's go to a
`DownloadListener`, not the protocol) and uBlock Origin. Passkeys are
rejected rather than missing: WebView has no WebAuthn unless the app opts in,
so `PublicKeyCredential` is undefined and `navigator.credentials.get` and
`create` fail at once with `NotSupportedError`, and a sign-in page falls back
to its other ways (checked on an emulator). It also identifies itself as a
WebView (`; wv` in the user agent, `X-Requested-With`), so it meets more human
checks than Helium does.

## On iOS

The browser is a WKWebView per chat, made by `BrowserChannel.swift`, and the
settings are Android's switch, less the upload policy, which
`AgentBrowser.trustedInput` hides since there are no uploads to govern. WebKit
serves no protocol an app can reach, so `WebKitConnection` answers the slice of
it the tab sends — the tab is the same code — in terms of the channel: a script
is `evaluateJavaScript` in the page script's named `WKContentWorld` (its
completion value is the answer), or `callAsyncJavaScript` in `.page` for the
agent's awaited script (see "Running a script" in `script.md`), a screenshot or
a screencast frame is `takeSnapshot` at one pixel per CSS pixel, the screencast
a few snapshots a second, each waiting on the last one's ack.
Cross-site frames are the subframe navigations the delegate saw, since a
challenge's sits in a closed shadow root. Anything else the tab could send says
it is not on iOS.

**Input is the page's own events**, made in the isolated world: a click is
pointer and mouse events and a `click` at the element under the point, a key
a `KeyboardEvent` with what it would have done done after (`execCommand`), a
wheel a `scrollBy` on the innermost scroller. iOS has no public way to inject
a touch, so a page sees every one as untrusted and none reaches into a
cross-site frame. `BrowserTab.trustedInput` is false, and that is what says
so: it reaches the turn as `ToolOffer.trustedInput`, where `browser_drag` and
`browser_upload` read it and are not offered, and a human check's
note sends it to the user through `browser_credentials_hide` rather than
suggesting a click. The card's "Open in a window" is `show()`, the real view
presented full screen, where the user's touches are real.

The views sit in a window of their own under the app's, visible so WebKit
keeps drawing and running them, and never key. A script counts as a gesture
to WebKit, so a focus the page script makes is a real one: in the app's own
window it brought the keyboard up over the app and zoomed the page into the
field. Each script is therefore followed by `endEditing` while the page is
not shown — the page keeps its focus, so typing still lands. A page with no
viewport tag is drawn at its 980 CSS pixels zoomed out, so a snapshot's rect
is scaled by the view's zoom. All of this was found and checked on the
simulator: typing, clicks, links, back, the screencast, screenshots of both
kinds of page, and `show()` and its Done. The app is suspended in the
background, so the browser works only while it is open, and a call made
otherwise says so. What it lacks beyond Android's: drag, uploads and downloads
(a download is a navigation WebKit cancels), the user's card input is as
untrusted as the agent's, and a way to stop a script once it runs: WebKit can
neither stop one nor end its process, so after the 30-second timeout a page
that stopped answering is dropped, and a script that never yields keeps
running until the app exits (see "Running a script" in `script.md`).

## Running a script

See `script.md` — `browser_evaluate` in the page's own world, the 30-second
timeout everywhere and only iOS's being a wait rather than a stop. Read it when
changing `browser_evaluate`.

## The file chooser

A page's file chooser is a native dialog, which neither the agent nor a
hidden browser can use, so it is caught instead: `_openChooser` turns on
`Page.setInterceptFileChooserDialog`, clicks the element the agent named —
the field itself, or a button that opens a hidden one, the common pattern —
and takes the `Page.fileChooserOpened` the click raises, with the protocol's
id for the field and whether it takes several files. `DOM.setFileInputFiles`
fills it; the page sees an ordinary `change` with the files in it.

## Downloads

A download lands in the chat's workspace, `downloads/` under it, which is
`BrowserTab.downloadDir`, set by the turn that hands the tab over. The
protocol's download behaviour is the browser's rather than a tab's, so one
directory per chat cannot be set on it: `Browser.setDownloadBehavior` with
`allowAndName` sends every download into `<cache>/browser/downloads/` under
the browser's id for it, and `_deliver` moves the finished file into the tab
it came from under its own name, ` (1)` added where one is there already. The
tab is found by `Browser.downloadWillBegin`'s frame: a tab's main frame has
the tab's id, a popup names its opener, and a frame inside a page is looked
up in each tab's frame tree. The agent hears of each one as a note on its
next browser result. A hidden browser refuses every download without this,
which is why it is set at every start. What could not be matched to a tab is
left in staging, logged, and cleared at the next start.
