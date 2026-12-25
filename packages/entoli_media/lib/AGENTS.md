# entoli_media

The bundled PDFium, FFmpeg and ImageMagick behind the core's `MediaPorts`, over
the C shim in `tool/media/shim`. MIT-licensed with the shim, unlike the rest of
the repository, so the closed-source enterprise client can take either without
AGPL obligations.

## Where the library is

`NativeLibrary.locate` resolves the shim per platform: Android's native library
directory (`BundledTools.nativeLibraryDir()`), `entoli_media.dll` beside the
Windows exe, `lib/libentoli_media.so` beside the Linux executable, and
`EntoliMedia.framework` beside the Apple executable. `ENTOLI_MEDIA_LIB` overrides
the path; `process` means the process itself. A missing library or symbol
returns null, logged through `logFailure`, so the app runs with the tools not
offered.

## The call

`entoli_media_call(op, request_json, &response)` and `entoli_media_free(ptr)`
are the ABI; responses are `{"ok":true,"result":...}` or
`{"ok":false,"error":"..."}` (`"Stopped."` when cancelled). `NativeTools`
implements `MediaPorts`, serializing calls through a queue over a long-lived
worker isolate so no transcode or page render blocks the UI. `cancel` raises the
shim's atomic flag from the UI isolate; every call clears it at entry.
`NativeTools.open({path})` resolves the shim, and `NativeTools.over` takes any
`MediaWorker` so tests drive ordering and cancel without the shim.
