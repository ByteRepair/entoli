# TinyASR

Dart FFI over TinyASR's C API (`include/tinyasr.h` upstream,
github.com/dkaraush/tinyasr): Telegram's streaming Zipformer, INT4 `.tzf`
packs, Apache-2.0. The Rust library is built in our fork's releases and
fetched by `tool/tinyasr/fetch.sh` (see `tool/tinyasr/AGENTS.md`), then
bundled per platform; this package only finds,
opens and drives it. `entoli_voice`'s `tinyasr_voice.dart` runs it in a worker.

- **The version is checked on open.** `TinyAsrLibrary.apiVersion` is the C API
  and pack format this binding and the catalog's pinned packs were written
  against; a library reporting another is refused, since a pack would be read
  differently. Moving it moves all three together: the fork's release
  (tagged `api<version>-…`), the catalog's HuggingFace revision, and this
  constant.
- **Finding it.** `TinyAsrLibrary.bundled` is entoli_shell's
  `BundledLibrary`, the layout entoli_media's shim is found by too;
  `ENTOLI_TINYASR_LIB` overrides it. Android's answer is a method channel, so
  a worker isolate is handed the path rather than looking. iOS takes it as
  `tinyasr.framework/tinyasr`, the App Store refusing a loose dylib.
- **Returned strings belong to the object** that returned them, valid until
  its next call; nothing is freed here but the models and sessions.
- **Only commits and end-of-turn are read.** `TinyAsrTurns` gathers committed
  words until a pause whose `p` is above 0.5 (the library's own threshold),
  or 2 s of audio with no new word where the head judged a pause wrong.
  Partials would redraw text the dock does not show; `replace` comes only with
  the paragraph model, which is not loaded.
- **tinylid picks the language** where none is set (`include/tinylid.h`, in
  the same library), over the union of the languages every installed pack
  declares in its `.tzf` (script variants and dialects included); the worker
  then loads the pack that declares the winner and opens the session in that
  code. A session is one
  language from its first word, so `TinyAsrDetection` holds the audio until
  tinylid is sure (0.6) or 8 s of speech have passed, then the session is
  opened and fed all of it. Asking is over the whole held audio, once a second
  from 3 s on; silence is dropped, not held.

`../licenses/tinyasr/LICENSE` is upstream's, embedded for the licence page by
`tool/gen_licence.dart`. The tests load a real pack and tinylid where
`ENTOLI_TINYASR_LIB`, `_PACK`, `_VAD` and `ENTOLI_TINYLID` are set, which CI's
`tinyasr` job does.
