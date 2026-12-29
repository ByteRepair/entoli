# Which language it is asked in

`Locale.getDefault()` until the Settings page offered anything else, and still
the answer where it is left alone. A phone is set to one language and its owner
speaks the phone's language at it — until they do not, which is the ordinary
case for anyone bilingual, and there was no way to say so.

So `settings.json` carries a `voiceLanguage`, a BCP-47 tag or null for the
device's, and it reaches both halves: the recogniser's intent, and `setLanguage`
on the synthesiser. Dart carries it per strategy, since that is where a session
is composed, but **`VoiceChannel` keeps one field for both** — the two halves
are built separately and land in the same object, and a language each would be
two answers to a question the user was asked once. Null is not a special case
below that field either: `asked()` resolves it to the device's locale in one
place, and the recogniser and the synthesiser both read it from there.
The settings page asks it once too: beneath the recognition model where the
system's engine hears, else beneath the speech model where it speaks.

**The list is the synthesiser's.** `getAvailableLanguages` is a plain getter on
a ready `TextToSpeech`, and every phone that can speak at all answers it. Naming
what the *recogniser* can hear is the harder half of the same question:
`checkRecognitionSupport` is Android 13 and up and needs a service bound, and
before that it is `ACTION_GET_LANGUAGE_DETAILS`, an ordered broadcast plenty of
services never answer. Asking the engine that will answer, and letting a tag the
recogniser dislikes descend the ladder in `system-engines-requests.md`, is the
cheaper shape of the same
outcome — and the ladder was already there for the device's own language.

A language is a **new session** rather than a live one. Changing it under a
running one would mean rebuilding the intent mid-utterance and setting a locale
on an engine with sentences queued behind it, for a setting nobody changes while
talking; the field is written by whichever half of the next session starts
first, and read from then on.

**A pick either engine cannot do is said out loud.** The recogniser's refusal
already walks the ladder and, at the end of it, names the language on screen.
The synthesiser's does not refuse at all — `setLanguage` returns a code, and
ignoring it leaves the engine speaking whatever it was speaking before, which is
an answer read out in the wrong language with nothing anywhere to explain it. So
the code is checked, the device's own is put back, and the fallback is a `Log.w`
in a release build like any other arm nothing draws.
