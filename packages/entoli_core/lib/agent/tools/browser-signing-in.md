# Signing in

See "The browser in detail" in
`packages/entoli_core/lib/agent/tools/browser.md`. What the user signs in with,
`browser_credentials_prompt`, `hold` and watching the tab. Read it when changing
them.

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

`hold` is the browser hidden from the agent: every browser tool but
`browser_credentials_hide` refuses with a message saying so while it is set,
and the user's own input from the card still works. The user sets it from the
card ("Hide from agent");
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
