# entoli_media

The bundled PDFium, FFmpeg and ImageMagick behind the core's `MediaPorts`, over
the C shim in `tool/media/shim`. MIT-licensed with the shim, unlike the rest of
the repository, so the closed-source enterprise client can take either without
AGPL obligations.

## Where the library is

`NativeLibrary.locate` resolves the shim through entoli_shell's
`BundledLibrary`, the per-platform layout TinyASR is found by too:
Android's native library directory, `entoli_media.dll` beside the Windows
exe, `lib/libentoli_media.so` beside the Linux executable, and
`EntoliMedia.framework` in the Apple app's Frameworks. `ENTOLI_MEDIA_LIB` overrides
the path; `process` means the process itself. A missing library or symbol
returns null, logged through `logFailure`, so the app runs with the tools not
offered.

## The call

`entoli_media_call(call_id, op, request_json, &response)` and
`entoli_media_free(ptr)` are the ABI; responses are
`{"ok":true,"result":...}` or `{"ok":false,"error":"..."}` (`"Stopped."` when
cancelled). `NativeTools` implements `MediaPorts`, serializing calls through a
queue over a long-lived worker isolate so no transcode or page render blocks
the UI. Each call has a `MediaCall` handle; cancelling it raises only that id
from the UI isolate, and a queued call cancelled before it runs never reaches
the worker. `NativeTools.open({path})` resolves the shim, and
`NativeTools.over` takes any `MediaWorker` so tests drive ordering and cancel
without the shim.

## Writes are staged

`MediaStaging` (`lib/src/staging.dart`) redirects every write op — `output`
for merge, convert and the image ops, `out_dir` for `pdf.render` — into a
temporary directory before the shim runs, and moves the result into its
destination only after the shim answers `ok`. A failure or stop deletes the
staging directory and leaves an existing destination untouched; the answer's
`output`/`files` are rewritten to the destination paths. The core passes the
chat's `.entoli-tmp` as `stagingRoot`; a direct `NativeTools` caller without one
stages under the system temp, so going through `NativeTools` never writes in
place. The shim itself is the raw layer beneath it and writes the path it is
given.

Dart's `jsonEncode` can emit lone UTF-16 surrogate escapes for arguments the
model produced, which yyjson's strict reader refuses; `NativeTools` replaces
them with U+FFFD before encoding, as the previous jsmn parser did.
