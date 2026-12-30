# The accounts

The detail behind "The accounts" in
`packages/entoli_integrations/lib/AGENTS.md` — where a platform has no source
of its own, IMAP and SMTP over `enough_mail` and CalDAV over HTTP. Read it
when changing the account fallbacks or the servers they reach.

## The accounts

Where a platform has no source of its own, email and the calendar reach the
user's account (`src/accounts/`), set up under the integration's pencil (see
"Settings" in `packages/entoli_core/lib/agent/integrations/AGENTS.md`).

**Email is IMAP and SMTP** (`AccountMail`, over `package:enough_mail`), on
Linux and Windows. A connection is opened per call and closed after it. Ports
993 and 465 are TLS from the first byte; any other is upgraded with STARTTLS,
and a server that offers none is refused rather than sent the password in
the clear. A draft is appended to the folder flagged `\Drafts`; a sent
message is appended to the one flagged `\Sent`, except on Gmail
(`X-GM-EXT-1`), which files what its SMTP sent by itself. A message id is
`<uid>:<mailbox path>`, the path last since it may hold anything.

**The calendar is CalDAV** (`CalDav`, over `package:http` and
`package:xml`), on Windows. The address the user gives is asked for its
principal, the principal for its calendar home, and the home for its
collections, each with the component types it takes and whether the user may
write it; a bare host is tried again at `/.well-known/caldav`. Only https is
spoken. `package:http` follows redirects for GET alone, so a PROPFIND or
REPORT follows them here. A resource holds one UID — the series and every
occurrence changed on its own — so changing or removing one occurrence
rewrites the whole resource, read afresh and put back under `If-Match` with
its ETag; removing one is an `EXDATE` on the series. iCloud keeps its
reminders out of CalDAV, so Tasks finds none there, and Google's CalDAV wants
OAuth, which this does not speak.
