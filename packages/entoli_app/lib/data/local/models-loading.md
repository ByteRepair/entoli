# Local model loading notes

See `AGENTS.md` and `models.md` for how models run.

## Loading one, and when

**Every model on disk is in the picker, and asking for one is what loads it.**
There is no model pick on the settings page and deliberately none: which model
answers is chosen where every other model is — the app default, a chat's own
settings, the title and classifier pickers. A pick here would have been a second
place to say the same thing and the one place that could disagree with the rest.
It also means a launch loads nothing at all, where it used to spend a minute and
a gigabyte restoring a pick the user might not have been about to use.

**What is loaded leads the On-device page.** "Running models"
(`OnDeviceSection`,
`packages/entoli_app/lib/ui/settings/on_device_settings.dart`) is the page's
first section rather than a row of LLM settings, three taps deep: it is what the
page is most often opened for. Each row has an Unload button
(`LocalEngine.stop`), loading and failed rows included, beside Unload all; a
warm-up of the model it unloads stops with it, since the prefill watches the
list rather than the buttons. A ready row says what the model takes up
(`LocalInstance.usage`), asked again every few seconds while something shows it
(`runningUsageProvider`): a llama.cpp server's resident memory, read off
`/proc/<pid>/status` since each model is a process of its own; an MLX model's
weights, counted by the Swift half when it loads, and its cache as the tokens it
held when its last generation ended, at the model's `kvBytesPerToken`, since
several share one process and its footprint would say nothing of which. Both are
numbers already known rather than asked of the model: a generation holds the
model for the whole of its prompt's reading, and a figure that waits on that is
blank exactly while it would be watched. Over the rows, the header says what
they take together (`LocalEngine.footprint`): on a Mac the model host's whole
footprint, which also holds what the models share — the runtime, the Metal
device, MLX's buffer cache — and elsewhere the rows added up.

**`Residency.serve` is the only thing that reconciles what is loaded with the
settings**, and there is no second path to forget. It answers from a model
already loaded under the same `LocalLoad`, reloads one loaded under a
different one, and loads one that is not loaded at all. Settings ride in per call
rather than being held, the way `LocalShell` re-reads its environment, so a
change reaches the next turn — and pointedly not the current one, which keeps a
context edit from pulling the model out from under a chat mid-reply.

**Two may be resident, and `maxLocalModels` is what says so.** The pair is not
symmetric, which is the whole reason the setting is worth having: a 0.8B naming
chats beside a 4B answering them costs far less than the 4B twice. Past the cap
the least recently served is stopped first, and stopped *before* the new one
starts — overlapping them would put two sets of weights in memory at once, which
is the thing the cap exists to prevent. Two is the ceiling rather than a number
to type: each is a process holding its own weights and its own `kvBudgetBytes`,
and a phone that could hold three is not the phone this is written for. With the
cap at one and a title model set, the two evict each other every turn; that is
the honest cost of one, and the reason to raise it.

**The client is what routes**, not the registry. An engine's client,
`LocalClient`, reads the model out of the request, serves it, and hands the
call to that model's `LocalInstance` — for llama.cpp an `OpenAiClient` on its
server's port, made once per server. **It rides on the provider rather than on
the registry**: `OnDeviceProvider` is an `LlmProvider` whose `client` is the
engine's, as `AppleFmProvider`'s is the framework's channel, so the registry never
compares a provider id against a reserved name — it knows nothing about who
its providers are. A
turn sent at a loading model waits; a turn sent at a model that will never load
gets the server's own last words as an `LlmException`, which for a model too
large to fit is the only place that is said at all.

The provider's `baseUrl` is empty, and that is not a placeholder standing in for
a real one — there is no single address for "on-device". Nothing reads it, since
the endpoint carries its own client, and an empty string keeps the registry's
cache signature still while servers come and go underneath it.
