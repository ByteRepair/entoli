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
- **Finding it.** `locate` checks `ENTOLI_TINYASR_LIB`, then where each
  platform's build puts it: the app's `Contents/Frameworks` on macOS (also
  from the model host, four levels inside), `nativeLibraryDir` on Android,
  beside the exe on Windows, `lib/` beside it on Linux. Android's answer is a
  method channel, so a worker isolate is handed the path rather than looking.
- **Returned strings belong to the object** that returned them, valid until
  its next call; nothing is freed here but the models and sessions.
- **Only commits and end-of-turn are read.** `TinyAsrTurns` gathers committed
  words until a pause whose `p` is above 0.5 (the library's own threshold),
  or 2 s of audio with no new word where the head judged a pause wrong.
  Partials would redraw text the dock does not show; `replace` comes only with
  the paragraph model, which is not loaded.

`../licenses/tinyasr/LICENSE` is upstream's, embedded for the licence page by
`tool/gen_licence.dart`. The test's last case loads a real pack where
`ENTOLI_TINYASR_LIB`, `_PACK` and `_VAD` are set, which CI's `tinyasr` job
does.
