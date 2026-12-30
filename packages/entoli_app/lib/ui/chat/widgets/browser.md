# The browser's pill, card and prompts

What the chat draws of the agent's browser above the composer: the pill in
`RunningStrip`, the card it opens, and what the browser asks the user for. What
the user's hands do in the card is in `browser-input.md` beside this file; the
sidebar's spinner is "The agent's browser, on screen" in `AGENTS.md`.

`browserRunning` gives the first pill of `RunningStrip`, standing alone, for as
long as the chat has a browser tab open — which is not turn-scoped: the tab
outlives the turn that opened it, until the chat is deleted or its own idle
timeout closes it (the process quits once no tab is open). It reads the tab
straight off `agentBrowserProvider` rather than through the controller's view
state, since the tab is the browser's, not the turn's — through a provider over
the tab's listenables, so the row rebuilds as the page changes — and draws
nothing on a mirrored chat, whose browser is on the device it came from. The
pill names the page's host; tapping it opens `BrowserCard`, a dialog of the
tab's screencast frames over its title and address. A hidden browser is
watchable through it, which is the point. It listens again when the tab is
reopened under it (`BrowserPage.opened`) and says so when the tab closes.

`BrowserPrompts`, the bar across the whole width above the row, draws the two
private paths of "Signing in" in `packages/entoli_core/lib/agent/tools/browser.md`. A
sign-in the agent asked for is `CredentialPanel`: the fields, obscured where the
agent said `secret`, with autocorrect and suggestions off, and Sign in and
Decline. What is typed lives in the panel's controllers and goes from them to
`submitCredentials`, cleared when the panel goes. A browser the agent hid is its
`reason` as a full-width button that opens the card, and the pill reads "hidden
from the agent" either way; the card has the "Hide from agent" toggle and, while
hidden, a band saying so with "Give back to agent".

An upload the user is to choose for is `UploadPanel`, over the sign-in panel's
place: "Choose file…" opens the platform's picker (`FilePicker`, several
files where the page's field takes several), Upload hands the paths to
`submitUpload`, Cancel cancels. **A message sent while one waits cancels it**, in the
composer's `onSend` before the send: what the user said instead is their
answer, the page's chooser is cancelled as a dismissed dialog would be, and
the agent's call says so.
