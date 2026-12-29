# On the desktops in detail

The detail behind "On the desktops" in `packages/entoli_browser/lib/AGENTS.md`
— Helium and its download, the launch and its environment, the tab's lifecycle
and the awake clock, recovering a dropped connection, hiding it, the view,
input and passkeys. Read it when changing the desktop driver.

## On the desktops

**Helium is the embedded one for its uBlock Origin**: pages come without the
ads and trackers, and without most of the scripts that would put text in front
of the model. It is fetched from `imputnet/helium-<os>`'s latest release —
the tag read off the `releases/latest` redirect, as the app's own update check
does — into `<cache>/browser/download/`: the AppImage on Linux, which runs
where it is put, the `.app` out of the dmg on macOS, the portable zip on
Windows. Installed whole beside it and renamed over, so a download that dies
leaves the last one working; the running browser is quit first, since Windows
will not replace a file in use.

`DesktopBrowser` launches the browser on the first call that needs it, with
`--remote-debugging-port=0`: it picks a port, which it writes to
`DevToolsActivePort` in the profile — nothing is guessed, so nothing can be
taken. Its environment is the one `environment` gives, whole: the app binds
`entoli_shell`'s `environmentWithoutAppImage`, the same a command gets, since
Helium's own AppImage runtime would read ours. A launch that exits 0 at once
is a browser handing off to a copy already open on that profile, and is said
as that. One that exits 21 is a browser already holding the profile's lock,
left by a crash or by an app that did not close it (an AppImage's browser
outlives its parent): the session's dispose closes the browser at exit, and
every launch first quits whatever process the lock names if it was started on
this very profile (`reapLostBrowser`).

**A tab belongs to its chat, and the process lasts while any tab is open.**
Each chat has its own tab, and the tab is in use while a `browser_*` call is in
flight, the chat's turn is running (`AgentBrowser.beginTurn`/`endTurn`), or
the chat's browser card is watching its screencast. Only when none of those
holds does the awake clock (`awake_clock.dart`) count it idle. `AwakeClock`
ticks with the wall clock and drops any gap past its suspend threshold,
reporting it as a resume, so time the laptop spent asleep never brings a tab
closer to closing. Settings > Agent Browser's idle timeout
(`agentBrowserIdle`, ten minutes by default, or Never) is read whenever the
deadline is rescheduled. Past it, `DesktopBrowser` closes that tab's page and
keeps its address for the next call, leaving the other chats' tabs and the
process running; when the last open tab is gone it quits the browser. The
address each chat last had is persisted in `<cache>/browser/tabs.json`
(`tab_urls.dart`), and a tab reopened after an idle close or an app restart
navigates back to it instead of `about:blank`; deleting the chat forgets it,
and Quit or Delete browser data clears the file.

**A dropped connection is recovered, not reported as a closed browser.** When
the DevTools connection ends without the driver quitting, `DesktopBrowser`
waits briefly to tell a process that exited from a socket that dropped. If the
process still answers, it reconnects through `DevToolsActivePort`, reattaches
each open tab to its target (opening another at its last address where the
target is gone) and resumes the download routing; if the process is gone it
relaunches with the same visibility and reopens every open tab at its last
URL, noting the restart. The same probe runs on resume from sleep. Only a
shown window closed by hand, an explicit Quit, or a restore that fails leaves
the old "The browser was closed." note.
Settings > Agent Browser's Quit is `close()`: `Browser.close`
over the protocol, then a kill if it has not gone in five seconds. Its Delete
browser data is `clearData()`: a launch in flight is waited out, the browser
quit, then the profile deleted whole — one profile whichever browser is
picked, so one button signs the agent out of everything. The Helium download
beside it is its own Delete.

**Hidden by default** (`agentBrowserVisible` off, written only when on): the
browser runs `--headless=new`, which is the real browser with no window, and
says so in its user agent — `HeadlessChrome`, the first thing a bot check
reads. So the first hidden launch of an executable each run asks it for its
user agent, quits, and launches again with `--user-agent` set to the same
string with `Chrome` in its place; by flag rather than per tab, so a
cross-site frame and a worker send it too. Every launch, window or none,
passes `--disable-blink-features=AutomationControlled`: remote debugging alone
sets `navigator.webdriver`, the second thing such a check reads. A hidden
browser is shown only when the user asks, from the chat's browser card ("Open
in a window"): it quits and starts again with a window, on the same profile and
page, and is hidden again from its next quit, idle or by hand. The agent has
no tool for it; whether the browser is on screen is the user's choice, and the
card already shows the page.

**One tab per chat**, so two turns at once do not navigate each other; a tab
the user closes is opened again on the next call, and is brought to the front
before each one — Chrome throttles a background tab until a screenshot of it
never arrives. Sub-agents get no tab: a fan-out on one window is workers
fighting over it.

What the model reads after every call is the view: title, URL, scroll
position, the interactive elements in view numbered `[n]`, and the text in
view. The page script (`page_script.dart`) runs in an isolated world, so the
page's own scripts cannot see or replace it. The world is made once per
document and kept: each one made lives until the page navigates, so one per
call would pile up hundreds on a long session in an editor. The numbers
live on the DOM as `data-entoli-ref`, so an element keeps its number for as
long as its document does. Cross-site frames are invisible to it — a separate
process, and a challenge widget's sits in a closed shadow root besides — so
they are read off the browser's target list and named on the view, and a
challenge frame or a page saying it is one adds a note telling the model to
screenshot and click, or to ask the user to solve it in the window.

Input is the protocol's, not the page's: a click is `Input.dispatchMouseEvent`,
which a page sees as trusted, arriving along a short eased path off the exact
centre; a drag moves in uneven steps. That is what lets a click by `x`, `y`
reach a checkbox inside a cross-site frame. Screenshots are taken at a scale of
one over `devicePixelRatio`, so a pixel in the image is a CSS pixel in the
viewport and a point read off one clicks where it was read — on a HiDPI screen
it would otherwise be off by the ratio.

`browser_scroll` is a wheel, and a wheel scrolls the innermost scroller under
it, so where it turns picks the target: the viewport's middle by default, a
`ref`'s centre or an `x`, `y` to scroll a panel or frame of its own. A webmail
body in an iframe is the case: with the wheel always at the middle, each
scroll would move the page around the frame and never the message in it. The view's
scroll position is the page's alone, so a scroll that leaves it where it was
says so, pointing at a screenshot for what did move.

**A passkey request freezes a hidden page.** Google's sign-in asks for one on
load; Chrome answers with a dialog of its own that takes input from the page,
and a headless browser has nowhere to draw it — so the page looks fine and
swallows every click, "Try another way" included. Each tab of a hidden browser
is therefore put under the protocol's virtual authenticators with their UI off
(`WebAuthn.enable`, `enableUI: false`): the request waits silently with no
authenticator to answer it, and the page stays clickable. A windowed browser
keeps the real dialog, which is how a passkey is actually used, so the card's
"Open in a window" (`show()`, noted to the agent since the restart reloads
the page) is the way to sign in with one.
