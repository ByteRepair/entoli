# The voice package

`entoli_voice` is the core's `Voice` port, in
`packages/entoli_core/lib/model/voice.dart`, implemented here, behind
`lib/entoli_voice.dart`: `registerVoice`, which the app's `main` calls once, and
`platformVoice` and `openVoiceModelStore`, which the app's `core/platform/`
binds to its model process and its downloads. Every platform has one, so the
composer's voice button is always drawn. What the port and the engines do is
"Voice mode" in `lib/AGENTS.md`.

## Android's libraries

**Android ships the libraries and downloads the models, like the desktops.**
sherpa's native code is in the APK again — it was excluded once, when Android's
voice mode was the system engines alone, and that exclusion is what the
fallback to sherpa reversed: the system recognizer cannot be relied on, and app
code cannot fix that (see "The system engines" in `lib/system-engines.md`).
Measured with `--split-per-abi`: the arm64 release APK went from 21.9 MB to
31.8 MB, the compressed size of onnxruntime and sherpa's two libraries, ~10 MB
per ABI (the 75 MB figure was a universal APK carrying all three). The models
are not in the APK; they are fetched through the settings page, exactly as on
Linux, so a phone that never picks a downloaded model pays only the ~10 MB.

## Where the rest is

- `lib/AGENTS.md` — Voice mode, Live calls, What listens and what speaks, A
  provider's models, The system engines, Where the models live, Hearing and
  speaking.
- `lib/system-engines.md` — The system engines in detail: the Android probe and
  its sentinel, what is asked and refused, the language, ending the utterance,
  one listener and two engines, mute, per side, and the Kotlin.
- `lib/speech-text.md` — Making a reply speakable: `speakable`,
  `SpeakableText` and `SentenceSplitter`.
