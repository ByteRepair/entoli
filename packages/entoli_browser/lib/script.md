# Running a script in detail

The detail behind "Running a script" in `packages/entoli_browser/lib/AGENTS.md`
— `browser_evaluate` in the page's own world, the 30-second timeout everywhere
and only iOS's being a wait rather than a stop, and what WebKit does with a
script it cannot stop. Read it when changing `browser_evaluate`.

## Running a script

**`browser_evaluate` runs the agent's script in the page's own world**, not the
page script's. On the desktops and Android it is `Runtime.evaluate` with no
`contextId`, `awaitPromise` and the protocol's timeout; on iOS
`WebKitConnection` turns the same call into `callAsyncJavaScript` in `.page`,
wrapping the expression in a `return await`, since `evaluateJavaScript` would
hand back an unresolved promise. `pageEvaluation` (`page_script.dart`) wraps
the script in the function-call and await for both. The call is not retried on a
navigation, since a script can have side effects, and a navigation it starts is
waited for before the view is read.

**A script gets 30 seconds everywhere, and only on iOS is that a wait rather
than a stop.** `_scriptTimeout` (`cdp_browser.dart`) is passed as
`Runtime.evaluate`'s `timeout`, and the reply waits `CdpConnection`'s
`scriptReplyGrace` longer: Chrome — the desktops and Android — terminates a
script still executing at it, and the page is still usable.
`callAsyncJavaScript` has no timeout and no cancel, so `WebKitConnection`'s
grace is zero and the same 30 seconds is only how long it waits, after which
the script is left to its page: `CdpConnection.answers` (overridden by
`WebKitConnection`) probes the page in the page script's world: one that
answers — a script waiting on a slow promise — is left alone and the timeout
is reported as on the desktops; one that does not is `discard`ed, which drops
its `WKWebView`, and the agent is told the page was closed. Its tab reopens at
the address it had on the next browser call.

**This is iOS's limitation: a script WebKit cannot stop outlives its page.**
WebKit has no public way to interrupt a script or terminate the web content
process running it — the private `_killWebContentProcess` is refused by App
Store review — and holds a shutdown-preventing scope until the process
acknowledges its page's close, which a script stuck in a loop never does. So
`discard` frees the tab and the view while the process spins on until the app
exits — where a healthy page's is shut down in the moment its view goes. The
simulator showed both: a probe answered in 5 ms on a page waiting on a promise
and never on one stuck in a loop, the dropped views deallocating at once, and
the stuck process still up minutes later while its healthy neighbour went the
same second.
