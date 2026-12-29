# What is asked, and what to do when it is refused

`startListening` takes an intent, and the two things Entoli puts in that intent
are exactly the two a phone can refuse: `EXTRA_PREFER_OFFLINE`, and the language
it is to be heard in. A phone with no downloaded model for its own language
refuses both together as `ERROR_LANGUAGE_NOT_SUPPORTED` — **"Recognition failed
(error 12)", which is what voice mode said instead of hearing anything, on a
device whose recognizer would have worked perfectly well over the network.**
`ERROR_LANGUAGE_UNAVAILABLE` is the same thing said one step more precisely, and
means the same to us.

So the intent has three shapes and they are a ladder: on-device in the language
asked for, over the network in the language asked for, and over the network in
whatever language the service itself is set to. A language error is a step down
rather than a fault, and only a device that has refused every shape is told it
has no speech recognition for that language. **On-device stays the first rung**,
since the rest of voice mode is on the device, and being wrong about it now
costs one fast refusal instead of the whole feature.

**Asking first is the obvious alternative and is the slower one.**
`checkRecognitionSupport` will name the languages a bound service has
downloaded, so on Android 13 the rung could be picked rather than found — but it
is a bind and a round trip of its own, paid at the start of *every* session
including the ones that were about to work, to save a refusal that arrives in
tens of milliseconds and sticks for the rest of the session. It is worth it for
the one thing a refusal cannot do: **the fallback is not meant to be permanent,
so the model is asked for.** `triggerModelDownload` is called the first time a
service turns out to be missing a language it could hold, so the session that
fell back to the network is heard on the device the next time voice mode opens.
Once per service, since it is a fetch rather than a retry. The platform decides
whether to prompt and whether to wait for wifi, and nothing here waits for it or
hears how it went.

**The tag is stripped rather than taken.** A locale carries whatever `u-`
extension it was set with — a calendar, a numbering system — and a tag a service
cannot parse is a language it does not support, which is the same error 12
arriving for a reason that has nothing to do with what the device can hear. The
script stays on: for `sr-Latn` and `zh-Hant` it *is* the language.
`EXTRA_CALLING_PACKAGE` goes in beside it because nothing fills it in for a
`SpeechRecognizer` session, and a service that wants to know who is asking
answers a request without it as `ERROR_CLIENT`.

Everything the walk learned is dropped when the session ends. It was learned by
failing, and a phone that has since been given the language pack — or the
recognizer, or the assistant setting — would otherwise keep paying for what was
true when voice mode was last opened. Within a session it is kept, so pausing
for a reply and unpausing does not walk it again.

**A refusal does not always arrive dressed as a language error.** A rung that
cannot work at all — offline preferred where nothing is downloaded, say — is
answered by plenty of services with `ERROR_NO_MATCH` or `ERROR_SPEECH_TIMEOUT`
instead, which are silence's codes and would restart forever a few hundred
milliseconds in, voice mode listening and deaf. What separates that from a room
with nobody in it is speed: genuine silence takes the service's own timeout to
report, several seconds, while a refusal comes back almost instantly. Each
request is timestamped, and two near-instant silences in a row descend the same
ladder a language error does — `onBeginningOfSpeech` clears the count, so a
rung that hears never steps down for being quiet. The worst case of being wrong
is two fast cycles nobody noticed.

**The remaining codes are three kinds rather than a list.** Silence restarts and
says nothing — except as above, where it refuses fast enough to be asked again.
Something happening elsewhere — the network, the server, one request too many,
a service that went away under the session — is backed off and tried again,
three times before it is called a fault, since each of those is a blink at least
as often as it is a wall; `ERROR_RECOGNIZER_BUSY` is here rather than among the
silences, cancelled first, because restarting into a recognizer still holding
its last session was an immediate retry landing on the same error, forever.
Everything else reports: no microphone, no permission, and an error code nothing
here has a name for, which is still worth showing with its number rather than
swallowing.
