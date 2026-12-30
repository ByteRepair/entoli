# Health

The detail behind "Health" in
`packages/entoli_core/lib/agent/integrations/AGENTS.md` — the types, their
entries and both stores. Read it when changing a health type or an entry.

## Health

`HealthIntegration` is the tools and the store's interface; what each type
means is `health_data.dart`, and a type is an object that acts for itself.
`HealthType` is sealed: a `TotalType` (steps, water) reads as one sum per
local day, the store deduplicating what two sources both counted, since raw
step samples from a watch and a phone add up to double; a `SampledType` reads
as each entry, the newest 300 — a `MeasuredType`, blood pressure, sleep and
workouts. Each type parses what `health_log` is given into its own
`HealthEntry` (`Measurement`, `BloodPressure`, `Amount`, `Sleep`, `Workout`),
and each entry words its approval banner and the JSON the model reads, so
the tools are a line each and adding a type touches one class. Every type
has one unit (kg, kcal, mmol/L…) so the model never converts, and the sleep
stages and workout activities are enums both platforms map to (Apple's
"core" sleep is Health Connect's light; an activity neither names is
`other`). The types read through `HealthStore`, an interface the
integration implements, so they need not import it. Its answers are numbers
and the app's own words, so it is `trusted`.

HealthKit never says whether reading was allowed: a refused type reads as
empty, and access is granted once its sheet has been shown. Health Connect
says, and a read it refused is the model's error. The skill tells the model
that no data is not proof of none.
