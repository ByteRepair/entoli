# Health

The detail behind "Health" in
`packages/entoli_integrations/lib/AGENTS.md` — the one contract both phones
answer, the two stores and `HealthKind`, Health Connect's screen and
HealthKit's entitlement. Read it when changing a health type, an entry or a
store.

## Health

`pigeons/health.dart` is one contract both phones answer, with one Dart class
over it (`PhoneHealth`). A type crosses as the core's `HealthType.id` and an
entry as one flat message in the core's units, which `PhoneHealth`'s two
exhaustive switches turn to and from the core's entries; a failure crosses
as a code and what was being done, which `PhoneHealth` words for the model,
the one place that names where each phone's user allows it. Each platform has one `HealthKind` per type, which
knows how its store holds it, reads a record of it and writes an entry of
it, so adding a type is one entry in `HealthKind.ALL` (Kotlin) and
`HealthKinds.all` (Swift); the class answering the contract only finds the
kind and hands it the work.

On Android it is Health Connect (`androidx.health.connect:connect-client`,
the plugin's one Maven dependency), available only where `getSdkStatus` says
so: built in from Android 14, an app of its own before. Its permissions are
asked on its own screen, an activity result (`PermissionController`'s
contract) rather than a runtime prompt, and it shows that screen only to an
app declaring an activity that explains why it asks: `HealthRationale`, which
hands the privacy policy on byterepair.io to the browser, under the action Android 13 and
older send and under an alias for the one 14 sends. The manifest declares a
read and a write permission per type, and the history past the 30 days
before the first grant. A session holds no totals of its own, so a workout is
logged as its session with an active-energy and a distance record over the
same span, and read back with what the store has over its span. `HealthAccess` asks: Health Connect stops showing its screen after two
refusals, so a first is remembered to tell the two apart, as
`RuntimePermission` does. Its calls are suspending and run on the main scope.
What it logs is marked a manual entry.

On iOS it is HealthKit — its entitlement and usage strings are in "Privacy
declarations" in `ios/AGENTS.md`. It is asked through HealthKit's async API,
and every answer is sent back on the main thread. A blood pressure is a correlation of two quantities,
so its permission is asked for and checked on those. A workout is logged
through `HKWorkoutBuilder`, its energy and distance added as samples so they
are its own statistics, as a watch's are.
