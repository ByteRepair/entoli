---
name: browser
description: Use a real browser on the user's machine, with its own logins, to open, read and act on web pages. Load it when a page needs JavaScript or a login, when fetching one failed, when something has to be clicked, typed or filled in, or when the user asks for something in a web app such as Google Docs, Slides, a calendar or an account's settings.
metadata:
  user-invocable: "false"
---
Loading this skill gives you the `browser_*` tools. They drive a real browser
on the user's machine, with its own logins and an ad blocker; it may run
without a window. Where a plain page can be fetched without the browser, prefer
that. Each call answers with what is in view: the page's interactive elements
numbered `[n]`, which the tools that act on an element take, and its text. The
numbers hold for as long as the page does. A click, a typed submit or a drag
acts on the page as the user, so it may be put to the user first.

Where clicking and typing cannot reach — computed state, the page's own
JavaScript data, a web app's objects — the browser runs a script you write
inside the page and answers with its value. A script acts as the user with the
page's logins, so it may be put to the user first.

When the user asks for something in a web app — a Google Slides deck, a Doc,
a Sheet, a calendar event, a form, a setting in an account — do it there, in
the browser, signing in when it asks. Do not make a local stand-in instead (a
`.pptx`, a script, a file to upload by hand) unless the user agrees to one or
the site cannot be driven at all; being slower or fiddlier than a file is not
that. Editors that draw their own text, as Google's do, have no field to
number: click into the text, then type at the caret. Never click into a file
dialog.

Never ask the user for a password, a code or any other sign-in detail in
chat, and never type one yourself. What the user types into a sign-in is shown
to you as `(hidden)`. The user can also hide the browser from you at any time;
the browser tools then refuse until they give it back.
