# Linux

The detail behind "Linux" in
`packages/entoli_integrations/lib/AGENTS.md` — Evolution Data Server over
D-Bus, the iCalendar text and recurrence shared with CalDAV, and MPRIS. Read
it when changing the Linux calendar, its task lists or the music player.

## Linux

Linux's halves are Dart over the session bus (`package:dbus`), no plugin code.

**The calendar is Evolution Data Server** (`src/linux/eds.dart`), the store
GNOME Calendar, Evolution and GNOME's online accounts share. Its bus names
carry a version (`org.gnome.evolution.dataserver.Sources5`, `Calendar8`), and
the newest each side offers is used; from `Calendar8` every write takes a flags
argument. The source registry lists the sources, each a keyfile whose
`[Calendar]` or `[Task List]` section makes it one; the calendar factory opens
one, starting its backend, and the opened book is kept, opened again only after
a failure. Without EDS the integration is not available.

EDS speaks iCalendar text, as CalDAV does, so what is shared lives in
`src/ical/`: the calendar itself (`IcalCalendar`, `IcalTasks`, over the
`IcalBook`s an `IcalBooks` lists, which `Eds` and `CalDav` both are), and
`ical.dart`, which reads and writes just enough of the format,
keeping every property it does not understand as it came, and a repeating
event is expanded here (`recurrence.dart`): `GetObjectList` answers the
series, not its occurrences. The rule parts beyond the common ones (`BYSETPOS`,
`BYWEEKNO`, finer than a day) are not expanded: such an event is listed once,
as repeating. An event written in a zone other than the device's is placed
through the system's tz database (`zoneinfo.dart`, TZif and its POSIX footer),
since Dart knows only the device's zone; where there is none on disk
(Windows), the copy `package:timezone` carries. An occurrence is changed alone as an
object of its own, built from the series where EDS keeps none
(`RECURRENCE-ID`, mod `this`). Ids are the source, UID and recurrence id,
base64url, so they stay opaque to the model.

**The music player is MPRIS**, whichever player is running, the one playing
first. Its library is searched as far as MPRIS shares one: the playlists, where
the player offers them.
