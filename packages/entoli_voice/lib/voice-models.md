# What listens and what speaks

The core's `model/voice_model.dart` is the catalog, as const data: five
recognition models and three speech ones, each naming its files, what it costs
to fetch, and which sherpa family runs it, and the system sentinels beside them
(Android's, iOS's and macOS's). A model Entoli can run is one someone wired an
engine for, so a new entry is a line there and a case in `sherpa_voice.dart`.

Recognition models are fetched **file by file** from HuggingFace — two to five
each — which skips the fp32 copies the release tarballs carry beside the int8
ones: the SenseVoice tarball is 999 MB for a 228 MB model. Speech models arrive
as the official `.tar.bz2` and are unpacked, the way they are published. bz2
in Dart runs at about 8 MB/s, so Kokoro spends a visible minute unpacking and
the progress bar has an "Unpacking" phase of its own; the work is in an isolate
so the bar can keep moving. `dart:io`'s native gzip would be twenty times
faster, and upstream publishes no `.tar.gz`.

**Kokoro is the only multilingual speech model in the catalog**, and it is
worth writing down why the list looks thin. Piper covers over fifty languages
one model at a time, which is a language picker rather than a multilingual
model; MMS covers a thousand at rough quality and one model each. sherpa-onnx
does ship smaller multilingual ones — Supertonic, 85 MB for five languages —
that nobody has wired an engine for yet. Whisper hears 99 languages and Kokoro
answers in two (three of its 103 voices are English), and the honest fix for a
third is one more const entry.

Silero's detector is the exception that ships: 644 KB, an asset of this package
(`assets/models/`) rather than a catalog entry, because voice mode that cannot
start until a second and invisible download has finished is worse to explain
than an app that is slightly bigger. Every model sherpa takes it takes as a
path, so it is copied out of the bundle on first use. Its MIT licence is an
asset too, read into `LicenseRegistry` the way the font's OFL is.

**A word is pronounced from a dictionary.** sherpa-onnx dropped espeak-ng, which
was GPL, in 2.0, and has no rules of its own to sound a word out with: one that
is in none of a model's `lexicons` is skipped, silently. Digits are in none of
them, so `rules` spells numbers, times and money out first. Kokoro's archive
carries its dictionaries; Piper's and Kitten's is sherpa's own English one,
fetched beside the model. `FileVoiceModelStore` does not count a voice without
them as installed, which is one downloaded for an earlier engine.
