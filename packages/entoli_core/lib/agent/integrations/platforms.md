# One source per device

The detail behind "One source per device" in
`packages/entoli_core/lib/agent/integrations/AGENTS.md` — which platform
implements which integration, the location fallback and `available()`. Read
it when changing a platform's integration or adding one.

## One source per device

A device has one implementation of a kind. Where the platform has its own source
the core's fallback is not bound beside it (`deviceIntegrations()` in the
adapter): the agent is never handed a guess where a fix was there to be had. The
location is CoreLocation on iOS and macOS, `LocationManager` on Android, and
ipinfo.io's guess from the IP address on Linux and Windows, marked
`approximate`.

The location is the only one with a fallback. Every other integration exists
on a platform only where the platform has an API for it, and is not listed
where it has none:

- **Calendar**: EventKit on iOS and macOS, `CalendarContract` on Android,
  Evolution Data Server over D-Bus on Linux. **Tasks** under it: EventKit's
  reminders, and Evolution's task lists; Android has no tasks provider.
  **Invitations**: Android answers one for the user (`calendar_respond`). On
  iOS `calendar_open_invitation` opens the system's event sheet, where the
  user answers, EventKit's participant status being read-only. macOS has no
  such sheet, and iCalendar's `PARTSTAT` reaches the organizer only where the
  server does the scheduling, so the rest have neither tool.
- **Clock**: AlarmKit on iOS, which lists and cancels what Entoli set; the
  Clock app's intents on Android, which can say only when the next alarm
  rings. The desktops have no alarm API.
- **Music**: the Music app over Apple Events on macOS (its songs and
  playlists searched), MediaPlayer on iOS (the library searched), whatever
  app is playing on Android through its media session (notification access;
  played by name through the play-from-search intent), MPRIS on Linux (its
  playlists searched), and the Global System Media Transport Controls on
  Windows (whichever app has a media session; no library is shared, so
  nothing is searched or played by name).
- **Email**: Mail over Apple Events on macOS, which reads, drafts and sends;
  the compose sheet on iOS and the compose intent on Android, which draft;
  the user's account over IMAP and SMTP on Linux and Windows, which reads,
  files drafts in the Drafts folder and sends.
- **Messages**: Messages over Apple Events on macOS, which lists the
  conversations and sends, with **Read Message History** under it reading
  `chat.db`; the compose sheet on iOS and the SMS intent on Android, which
  draft.
- **Health**: Health Connect on Android, HealthKit on iOS, one contract
  for both. Neither desktop has a health store an app can reach.
- **External Files**: folders picked from the system's file picker on iOS
  and Android, which is where every cloud provider on a phone hands its
  files over (iCloud Drive, Google Drive, Dropbox, Nextcloud), so one picker
  reaches them all with no account of ours. The desktops have none and need
  none: their providers sync to ordinary folders, which a work folder grants.

Where a platform has no source of its own for the calendar (Windows), the
user's account over CalDAV stands in, its task lists as Tasks. Evolution's
calendar and a CalDAV server's are one class, `IcalCalendar` in the adapter,
over the books of an `IcalBooks`.

`available()` is how a device without the service is left out: Linux without
Evolution, a phone with no mail app or that cannot text, an Android with no
clock app. `DeviceIntegrations.states()` skips an integration that is not, and
its children with it.
