# The browser in detail

The detail behind "The browser (the `browser_*` tools)" in
`packages/entoli_core/lib/agent/tools/AGENTS.md` — the port, the tools and
how they are gated, uploads, notes of what the user did and signing in.
Read it when changing them.

## The browser (the `browser_*` tools)

A real browser window, with a profile of its own under
`<cache>/browser/profile/` so a login the agent makes is kept, driven over the
Chrome DevTools Protocol. `AgentBrowser` is the port
(`packages/entoli_core/lib/model/agent_browser.dart`), implemented by
`DesktopBrowser` on the desktops and `WebViewBrowser` on the phones in the
`entoli_browser` adapter, bound in
`packages/entoli_app/lib/core/platform/host.dart` — iOS's through a stand-in
for the protocol — `UnavailableAgentBrowser` where there is none, and the
settings category is not drawn where `available` is false. `beginTurn` and
`endTurn` mark a chat's tab as needed while its turn runs, so the desktop
driver does not reclaim it; `closeTab` drops it when the chat is deleted.
How the browser is launched, hidden, read and driven, its idle timeout, the
per-tab lifecycle, the phones' web views, the file chooser and downloads are
in `packages/entoli_browser/lib/AGENTS.md`. Settings > Agent Browser writes
`agentBrowser`: null off, `embedded` for the downloaded Helium, or a
Chromium-family executable's path, detected or picked with a file picker and
launched once to prove it answers before it is saved, and `agentBrowserIdle`
for how long a desktop tab may go unused. Firefox is not offered: it speaks
WebDriver BiDi, not this protocol.

The tools are `BrowserScope`'s (see "Tools" in `packages/entoli_core/lib/agent/tools/AGENTS.md`), opened by the `browser` skill. A
`webfetch` that met a wall names the skill.

`browser_screenshot` is offered only where the model reads images
(`ModelInfo.readsImages`, unknown counting as yes, as the client does); its
image rides the result the way a generated one does. Given `path`, it is
written there instead and the result names the path, with no image on it; the
write goes behind the same workspace gate and read-before-overwrite check as
any other file.

**Typing is two things.** `browser_type` with a `ref` replaces a field's text
— click it, select its contents, insert. Without one it types at whatever has
focus, key by key: an editor that draws its own text (Google Docs, Slides,
Sheets) has no field to number, and reads keydown from a hidden editable in a
frame it moved focus to, so the model clicks into the text and types with no
`ref`. Typing into a numbered frame instead was what failed in practice — the
click on the frame's centre took focus away from the text. `browser_press`
is one key with modifiers held, the shortcut path; a Control or Meta letter
inserts nothing and names its editing command (`editingCommand`), as the
card's keyboard does.

**Gating is the browser's own, and the classifier by default.** A banner at
every click made a task unusable, and scoping by URL fails the tasks that
cross sites; the classifier lets an ordinary action through and puts an
uncertain one to the user. Settings > Agent Browser's "Before the agent
acts" (`agentBrowserApproval`) is `never`, `classifier` or `always`, mapped
onto the gate's modes and used *in place of* the turn's `approveMode` for the
browser's tools alone. What it gates: opening a page, a
`webfetch` of its URL so a host rule covers both, and a click, a typed field,
a key, a drag or a script (`browser_evaluate`), with the element and page it
acts on as the banner's text and the classifier's `action` argument —
`{"ref": 12}` says nothing to either. The standing rules decide before any
mode, so a host the user denied stays denied under `never`. Scrolling, reading
and going back are never gated.

**`browser_evaluate` runs in the page's own world.** It takes an expression or
a function (called with no arguments) and awaits a promise; the value comes
back JSON-serializable, and the call answers with the page as it left it. It is
not the page script's isolated world: the page's own scripts share it, which is
what lets it read the page's variables and frameworks, and what lets them see
it. It is gated as acting on the page, with the script and page in the banner
and the classifier's `action`. It does not run while a sign-in is being filled
in, nor on an origin the user signed in on through the panel, since a script
could read what they typed in a form a scrub would not know. On the desktops
and Android the protocol stops a script that runs past 30 seconds and the page
stays usable; WebKit on iOS cannot interrupt one, so there the 30 seconds only
ends the wait: a page left unable to answer after a script timed out is closed
and the next browser call opens it again at its address, and the process
running a script that never yields goes on until the app exits.

### Uploads (the `browser_upload` tool)

**Uploads are their own scope**, `agentBrowserUploads`, apart from "Before
the agent acts": a file leaving the machine is a different question from a
click, and the user can take it from the agent while leaving the agent
everything else. `classifier` is the default — the classifier is shown the
files' whole resolved paths (where they come from is most of the question)
and the element and page they go to, and its rubric denies keys, credential
stores and profiles outright. `allow` asks nobody. `user` takes the paths
out of the tool's schema altogether (`BrowserUploadTool` reads the policy): the
call opens the chooser and waits on the chat's `UploadPanel`, where the user
picks with the system's own file picker and presses Upload. Cancel, or a message
sent instead, is `cancelUpload`: the field gets a `cancel` event, which is what
dismissing the dialog would have told the page, and the agent's call fails
saying which. The `user` tool parks the turn on the user, so a turn with nobody
to answer is not offered it.

### What the user did, told to the agent

The user moves the page from the card, hides and gives back the browser, and
quits it, and the agent has to hear of it — but a turn is never handed a
message mid-flight (see "The projection" in
`packages/entoli_core/lib/model/projection.md`). So the tab keeps notes, and
`BrowserTool.noted` puts them at the head of the agent's next browser result,
success or refusal, as "Since your last browser call:". A tool result is in the
log, so the note is part of the conversation from then on and a reload words it
the same. What is noted: the user's back and forward with the address reached
(`historyBack` is the user's back; the agent's `back` leaves no note, it being
the agent's own move), reload, hiding and giving back (the agent's own hide is
not noted back to it), the quit with who quit it (`close(why:)`: the user, the
window closed by hand, or a restore that failed), a tab closed for idleness
(the next call reopens it at its remembered address), a browser restarted
after its connection dropped or the machine slept (and the page it reopened),
a restart (the settings changed, or the user opening a window from another
chat's card, which every chat's tab but the showing one hears of), and one
"clicked or typed in the page" however much the user did — never what they
typed. A note is scrubbed of sign-in values as it is written, since the
quit it may describe drops them. A note waits for the agent's next browser call,
in this turn or a later one; an agent that never uses the browser again is never
told, and does not need to be.

### Signing in

**What the user signs in with never reaches the agent, the backend or the
log.** Both private paths live on the tab, which the chat reads directly (as
it does for the chip), so the values go from the chat's panel to the tab to
the page and nowhere else — no `AgentEvent` carries them, so no recorder,
projection or sync ever sees them.

`browser_credentials_prompt` takes fields (a numbered element, a label,
`secret`) and the clicks that submit them. The tab publishes the request,
the chat draws a panel, and the agent's call waits on
`requestCredentials`. On Sign in the tab types each value in, marks each
field `data-entoli-secret` before it does (the page script then shows its
value as `(hidden)`, as it does every password field), makes the clicks, and
only then answers the agent with the page as the submit left it. No
screenshot is taken while it types. Marking is not enough on its own: a page
echoes what was typed — a GET form puts the password in the address, a
failed login puts the email back in a new field — so the tab also holds the
values in memory until the browser quits and takes them out of every text the
agent is answered with, raw and URL-encoded. Short values (under four
characters) are not held, or a two-letter one would blank half the page.
Pictures cannot be scrubbed, and a sign-in page shows the values back (the
account chip on Google's password step, the email after a failed login), so
the tab refuses screenshots on the origin a sign-in was filled in on until
the browser quits, pointing the agent at `browser_page_text`. A site the
sign-in redirects to is not blocked; a sign-in the user did by hand behind a
hold is not known, so not blocked either. An error while filling names the
field, never what was being typed into it. A sign-in over several pages is one
prompt per page, since the second page's fields do not exist until the first is
submitted.

`hold` is the browser hidden from the agent: every agent browser tool refuses
with a message saying so while it is set, and the user's own input from the
card still works. The user sets it from the card ("Hide from agent");
`browser_credentials_hide` sets it with the agent's `reason`, which the chat
draws as a button that opens the card, and **waits until the user gives the
browser back** rather than returning at once — an agent told only that the
browser refuses tends to give up or end its turn. Stopping the turn ends the
wait and leaves the browser hidden, since the user may be mid-sign-in. A quit
is different: the hold and any sign-in or upload waiting in the panel end
with the browser (not through `unhide`, since nobody gave it back — the quit is
the note), so the chat's button goes and the agent's waits answer. Both tools
park the turn on the user, so they ride `ask`, as `present_plan` does: a
headless turn is not offered them.

The chat watches its tab through two things on `BrowserTab`: `page`, the
title and address while the tab is open and null once it is not, and
`frames()`, the browser's own screencast (`Page.startScreencast`). The
screencast is what makes a hidden browser watchable — it renders with no
window — and it is started on listen and stopped on cancel, so nothing is
encoded while nobody looks; Chrome waits for each frame's ack before the
next, so a slow viewer slows the stream instead of queueing it. See "The
agent's browser, on screen" in `packages/entoli_app/lib/ui/chat/widgets/AGENTS.md`.
