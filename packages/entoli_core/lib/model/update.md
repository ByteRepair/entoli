# The automatic update

See `AGENTS.md` for the section index.

## The automatic update

A desktop build replaces itself with the release the newest tag names. The tag
is read from where `https://github.com/ByteRepair/entoli/releases/latest`
redirects — no API, no rate limit — and compared with the running version by
`versionIsNewer`. `app_update.dart` holds the pure decisions (repo, the three
asset names, the comparison) and `AppUpdateHost`; `DesktopUpdater` in
`packages/entoli_app/lib/core/platform/update.dart` is the platform half — see
"Putting the update in place" in
`packages/entoli_app/lib/core/platform/AGENTS.md` for what putting a build in
place means per platform.

Settings > General > Update shows only where the port serves
(`appUpdateHostProvider`, overridden in `main` like other platform ports;
`UnavailableAppUpdateHost` elsewhere — no phone sees a row). It holds two
app-level bools in `settings.json`, both **on by default and written only when
off**, so an older settings file gets the on defaults: Automatically update
(`autoUpdate`) is the check, and Update indicators (`updateIndicators`) is its
progress notice, not an advanced setting, dead while Automatically update is
off. The check runs in `main` at startup, unawaited: a tag is a network round
trip and a release a download, and nothing waits. **Check Now** runs the same
check whatever the setting says, through `AppUpdateHost.checkNow`, and answers
what came of it (`UpdateOutcome`) so the page can say an up-to-date build, one
the updater cannot replace, or a failure — the last logged, as every one is.
It reports `UpdateStatus` stages through `onStatus` to the notice in
`packages/entoli_app/lib/ui/update_indicator.dart`, which shows the download's
progress — with `updateProgressLabel`'s `6MB/180MB (3%)` beside the bar — and
then its completion, which stays five seconds and takes itself away. Until
then the user swipes it away or closes it; either way it stays away for the
rest of that update, and the next one starts clean, as does turning the
setting back on.

Nothing is put in place before the download arrives whole — bytes counted
against the declared length, the one truncation being the one that arrives as
success — and a check dying at any point takes back its own staging. The
check runs once per process, not per session: a restore's restart is the same
process, and a second check would arm a second Windows exit-waiter over the
first's. A debug or profile build checks nothing, a Linux not running from an
AppImage checks nothing, and a check with no network gets one `logFailure`
line and no retry.
