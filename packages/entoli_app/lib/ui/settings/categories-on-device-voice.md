# On-device and Voice

## On-device

**On-device** is the model that answers without a network — the pick, what it
runs on, and the catalog it is downloaded from; beside Terminal rather than
under LLMs, since it is a machine question rather than a question about models,
and a model loaded there appears under LLMs like any other. TinyASR is one row
in that catalog: its shared facts are on the heading (one model, one shared
tinylid) and its 38 language packs are child rows behind the expand button,
the languages each `.tzf` declares first and the pack codes under them.

## Voice

**Voice** asks how you talk first (`VoiceStyle`, `ScopedRadios`): taking turns,
a conversation, or realtime, each with a line on what it does, and then shows
only the models that way uses. **The way is picked, never read off the
models**: pickers whose combination decided it left nobody able to say what the
page would do, and a way missing a model is not ready rather than another way.
Realtime answers in a voice of its own, so its speech model is labelled for what
it still does, reading messages out. **Each picker has a provider's Default**,
the model it suggests for that half (`transcriptionModel`, `speechModel`,
`liveModel` on `LlmProvider`, the light default for what talks), resolved when
voice mode starts (`voiceRecognitionSlot` and its kin in
`app/voice/voice_slots.dart`) and Automatic goes by it, like every other role's
(see "The model catalog" in `packages/entoli_app/lib/ui/widgets/AGENTS.md`). A
suggestion need not be on models.dev, which lists few voice models. **A
provider's voice is picked from its list** (`speechVoices`, `liveVoices`, the
first used until one is picked, and in place of a pick made for another
provider's model: `voiceAmong`), since a request naming none is one some refuse;
it is typed only where the provider lists none. Under the pickers are two
fields that never appear together, because each belongs to a kind of engine:
which voice, for a downloaded model, and which language, for the device's own —
see "Which language it is asked in" in
`packages/entoli_voice/lib/system-engines.md`. Where Android's assistant gesture
lands is a section under the same category rather than a category of its own:
what the gesture opens is voice mode, so it is the same feature approached from
the other end, and its two questions were a category with two lines in it. Both
the pickers and the downloads and that section are drawn only where the ports
say there is something to configure or to fetch — `Voice.hasModelCatalog` and
`AssistantLaunch.hasGesture` — which is why iOS draws the pickers and downloads
but not the assistant section. It keeps a file of its own all the same, since every other
file here is one subject; see "Being the assistant".
