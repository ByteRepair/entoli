# What listens and what speaks

The core's `model/voice_model.dart` is the catalog: the recognition models and
three speech ones, each naming its files, what it costs to fetch, and which
engine runs it, and the system sentinels beside them (Android's, iOS's and
macOS's). A model Entoli can run is one someone wired an engine for, so a new
entry is a line there and, for a new family, a case in `sherpa_workers.dart`.

**Recognition is TinyASR first, Whisper small beside it.** TinyASR
(`packages/entoli_tinyasr/`) is Telegram's streaming Zipformer: 38 INT4
language packs, 30 to 40 MB each, from one language to twelve. The catalog offers
**one TinyASR model**, built over whichever packs are installed:
`TinyAsrPack` is a download and a record, never a served model, and On-device
settings draws the packs as one expandable group under the model's own row.
A pack's languages are **what its `.tzf` declares** (TZF3's text settings,
pinned in the catalog where they say more than the pack's name: `uz-Latn`,
`uz-Cyrl`, `zh-Hans`, `zh-Hant`, `no-Nynorsk`, `sr_latn`, the Arabic dialects),
not the name split; its row names each language once. The voice language field
lists every declared code the installed packs cover, so a script variant or
dialect is pickable. A pack hears **one language per session**: `voiceLanguage`
where set (`languageIn` in `tinyasr_voice.dart`), else what tinylid hears —
over the union of every installed pack's declared languages, loading the pack
that declares the winner and opening the session in that exact code — else the
device's language, else a pack's first. tinylid is **one file the model owns**,
`stt/tinyasr/tinylid.bin` (4 MB): the first pack installed fetches it and the
rest share it, and deleting the last pack deletes it. Packs installed before
that each kept a copy beside their `.tzf`; the store adopts one into the model's
directory and drops the others on its first scan. Whisper small is
the one fallback: any of 99 languages, unasked, at five times the size. Whisper
tiny and base, Moonshine and SenseVoice are no longer offered; one installed
runs from its record (see "Where the models live" in `AGENTS.md`), so a pick of
one keeps working, and settings list it to be deleted. No migration moves a
pick off them: one to a pack not downloaded would leave voice mode deaf.
`legacyVoiceModels` only describes such a download from before records, once;
`tinyasr-model` is the entry that turns a saved pack pick into the one model.

Packs and their files are pinned to one HuggingFace revision, the library to a
ByteRepair/tinyasr release (`tool/tinyasr/AGENTS.md`): a pack's format is
versioned against the C API (`TinyAsrLibrary.apiVersion`). Packs are published
gzipped only, which is `VoiceGzip`: saved as `.gz`, gunzipped in an isolate,
the `.gz` deleted. Their VAD is the bundled Silero below.

sherpa's recognition models are fetched **file by file** from HuggingFace,
which skips the fp32 copies the release tarballs carry beside the int8 ones:
the SenseVoice tarball is 999 MB for a 228 MB model. Speech models arrive
as the official `.tar.bz2` and are unpacked, the way they are published. bz2
in Dart runs at about 8 MB/s, so Kokoro spends a visible minute unpacking and
the progress bar has an "Unpacking" phase of its own; the work is in an isolate
so the bar can keep moving. `dart:io`'s native gzip would be twenty times
faster, and upstream publishes no `.tar.gz`.

**MLX's two are Apple-only** (`mlxEngines`, offered where the handshake says
`mlx: true`): Whisper large-v3-turbo (`mlxWhisper`, 99 languages, 463 MB) and
Phonon 31M (`mlxPocket`, English). Both are fetched file by file at a pinned
revision; Whisper's weights are mlx-community's conversion and its tokenizer
files OpenAI's, since the conversion ships none and mlx-audio-swift reads
them. `mlx_voice.dart` loads each by directory with the mlx-audio family it
is (`whisper`, `pocket_tts`), because Phonon's own config names a type
mlx-audio-swift 0.2.0 does not know.

**Kokoro is the only multilingual speech model in the catalog**, and it is
worth writing down why the list looks thin. Piper covers over fifty languages
one model at a time, which is a language picker rather than a multilingual
model; MMS covers a thousand at rough quality and one model each. sherpa-onnx
does ship smaller multilingual ones — Supertonic, 85 MB for five languages —
that nobody has wired an engine for yet. Whisper hears 99 languages and Kokoro
answers in two (three of its 103 voices are English), and the honest fix for a
third is one more const entry.

Silero's detector is the exception that ships: 2.2 MB, an asset of this package
(`assets/models/`) rather than a catalog entry, because voice mode that cannot
start until a second and invisible download has finished is worse to explain
than an app that is slightly bigger. Every model sherpa takes it takes as a
path, so it is copied out of the bundle at startup (`Voice.engines`), and
again on a listen where that failed. It is the v5 graph,
TinyASR's pinned `silero_vad.onnx`: TinyASR refuses v4, and sherpa reads
either, deciding by the graph's inputs. Its MIT licence is an
asset too, read into `LicenseRegistry` the way the font's OFL is.

**A word is pronounced from a dictionary.** sherpa-onnx dropped espeak-ng, which
was GPL, in 2.0, and has no rules of its own to sound a word out with: one that
is in none of a model's `lexicons` is skipped, silently. Digits are in none of
them, so `rules` spells numbers, times and money out first. Kokoro's archive
carries its dictionaries; Piper's and Kitten's is sherpa's own English one,
fetched beside the model. `FileVoiceModelStore` does not count a voice without
them as installed, which is one downloaded for an earlier engine.
