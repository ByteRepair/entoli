# Android's own engines

**iOS is the same story over Apple's engines, and simpler.** See "Voice mode"
in `ios/AGENTS.md` for the contract, the recognizer, the grants and what the
simulator cannot do.

A phone already has a speech recognizer and a speech synthesiser, and until this
landed voice mode ignored both and asked for a download first. So on Android
voice mode **is** the OS: `TextToSpeech` and `SpeechRecognizer` behind the
`agent_chat/voice` channel, with nothing to fetch — and that is still the
default wherever the device's engines answer, with sherpa beside them for the
picks that name a downloaded model.

**Why the system engines went first, and why sherpa came back beside them.**
sherpa ran on the CPU, and there was no way to change that: the
`libonnxruntime.so` in the pub package exports exactly two execution-provider
factories, `..._CPU` and `..._Nnapi` (checked with `nm -D`), XNNPACK and QNN are
named in its strings but have no code in the build, and ONNX Runtime has no
Vulkan, OpenCL or GPU provider for Android at all. NNAPI is the only accelerator
route and it is a bad one — deprecated in Android 15, frequently *slower* than
ORT's own kernels because unsupported ops fall back to `nnapi-reference`, and it
crashes outright on VITS TTS (k2-fsa/sherpa-onnx#2443). So the system engines
answer where no provider does and nothing is downloaded: they run on whatever
silicon the phone has, and a phone whose recognizer works has no reason to spend
140 MB of flash on Whisper.

**What brought sherpa back is a phone where the system recognizer is not
merely absent but unusable, and app code cannot tell the difference.** The
recognition service is chosen by the user, system-wide, and on Android 12+ the
framework gives a bound service microphone capability only where it is that
pick or a preinstalled system app — a service that is merely *installed*,
however well it works for the keyboard, binds fine, opens its session, and then
receives no audio at all: one RMS reading at the silence floor, no partials,
`ERROR_SPEECH_TIMEOUT`, indistinguishable from a broken microphone from here.
GrapheneOS with sandboxed Google services is the case in point — any de-Googled
phone too: the recognizer that resolves is not the system default, and the
session hears silence. No probe from the app can make the framework trust the
service, and which service it trusts is the user's setting, not the app's, so
the honest answer is the other engine: pick a downloaded model and listen
through sherpa, the same way the desktops do. See "Android's libraries" in
`../AGENTS.md` for what that costs the APK. The same
fact is why the probe reports the system's pick rather than any installed
service — see "The probe's answer" below.

**What that costs on a phone with neither system engine** is a choice the page
offers either way: an install — RHVoice for speaking, FUTO
VoiceInput for hearing — or a downloaded model from the catalog, which every
platform sherpa runs on draws beside the engines; iOS offers no install, which
is why its `hasEngineInstalls` stays false and the block is Android's alone.
`_MissingEngines` in the app's `ui/settings/voice_settings.dart` is the engines'
half said on the page, with the links, drawn from whether the device has them —
and, for the recognizer, from whether the system's pick has been made. Nothing
has to be told when one arrives: the next launch asks the device again.

The probe needs the manifest's `<queries>` block, and that is the trap in it:
from Android 11 an app sees only the packages it declares an interest in, and
both service queries are answered out of that view. Without it they report
nothing on every modern phone rather than only on the ones that genuinely have
nothing — which is a default that quietly stops working, in the direction that
looks like a device problem.

**The probe asks which service a session would connect to, rather than whether
one exists**, and the difference was a bug that looked like a device problem
too. `SpeechRecognizer.isRecognitionAvailable` is true when *any* installed
package declares a `RecognitionService`, while the one-argument
`createSpeechRecognizer` connects to the one named in
`Settings.Secure.VOICE_RECOGNITION_SERVICE` — and an unset setting is
`ERROR_CLIENT` the moment the session opens, which is voice mode saying
"Recognition failed (error 5)" before it has heard a word. A phone with a
recognizer installed and no assistant chosen is the ordinary way to be there.
So `recognitionServices` picks the components, `listen` binds from it, and the
probe reads the same key through `chosenRecognizer` — one place owns what the
setting says. There is no public API for the setting, so it
is read as a key — the constant itself is hidden.

**The probe's answer is the system's pick, and that is what decides whether
the sentinel is offered at all.** Since only the chosen recognizer hears
anything (above), the offer follows the setting: a sentinel reaches the picker
only where the user has made the system-wide pick, and an unset one is the
missing-engine block's to explain — named as the setting it is, with the
system path to set it and the catalog in `system-engines.md` as the other way
out.

**It answers with a list where there is no pick, and with the pick alone where
there is one.** A service cannot be asked anything before it is bound, and a
phone can carry one that holds no model at all with the one that would have
worked listed behind it — so where Android has been told nothing, a service that
never connects or that refuses every shape of the request in
`system-engines-requests.md` is fallen past
rather than reported, and only the last one's refusal reaches the user. Where
the user *has* chosen a recognizer, walking past it would hand the microphone to
another company's service, over the network, without saying so. That is not a
choice to make in a private Kotlin helper, so the walk is one service long and
the refusal is theirs to see.

`ERROR_CLIENT` is also what the framework's own `RecognitionService` answers a
`startListening` on a listener that is still in a session, so the same error
means two things: a restart posted from `onError` landing before the last
session was closed, and one that never connected. **What tells them apart is
whether a session ever opened**, which is what `onReadyForSpeech` says and what
`sessionOpened` holds — so the first is retried once, 200 ms out rather than on
the next turn of the looper, since a tear-down is what is being waited for, and
the second falls to the next service. A count with a threshold was the other
answer and it spends four failed binds arriving where the flag already is.

The same hazard is why **stepping down the request ladder rebinds rather than
re-listens**. The rung just refused can leave its session tearing down for tens
of milliseconds after; a `startListening` for the next rung on the same
recognizer inside that window goes out beside it, and a service that takes
both answers the second with a session that opens and then reports nothing at
all — no partials, no results, no error. Stepping down destroys the recognizer
and starts the next rung on a fresh one, 200 ms out, which is the shape the
service walk and the busy error already used.

Reporting an error destroys the recognizer, and that is `fail` rather than a
line in each branch. Voice mode is in its failed state from that moment — the
Dart side has no way back short of leaving the screen — so a recognizer left
bound is a microphone held for a screen that has given up, and worse, one the
next unpause would drive on rather than resolve a service again. A phone that
had one installed while the app was open gets it that way.
