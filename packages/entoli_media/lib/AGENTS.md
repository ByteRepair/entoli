# entoli_media

The three core media ports (`PdfTools`, `MediaTools`, `ImageTools`) over the
C shim in `tool/media/shim`. MIT-licensed with the shim, unlike the rest of
the repository, so the closed-source enterprise client can take either without
AGPL obligations.

## Where the library is

`NativeLibrary` resolves the shim per platform: Android's native library
directory (`BundledTools.nativeLibraryDir()`), `entoli_media.dll` beside the
Windows exe, `lib/libentoli_media.so` beside the Linux executable, and the
process itself on Apple platforms, where the shim is linked statically with
PDFium and ImageMagick inside and FFmpeg's frameworks embedded. A missing
library or symbol returns null, logged through `logFailure`, so the app runs
with the tools simply not offered.

`ENTOLI_MEDIA_LIB` overrides the path for local testing: the host target's
`tool/media/build.sh` writes a dylib/so/DLL and the smoke test points at it.

## The call

`entoli_media_call(op, request_json, &response_json)` and
`entoli_media_free(ptr)` are the whole ABI; responses are
`{"ok":true,"result":...}` or `{"ok":false,"error":"..."}`. Every call runs on
a long-lived worker isolate, one at a time, so a transcode or page render never
blocks the UI isolate. `entoli_media_cancel` raises the shim's atomic flag from
the UI isolate (`entoli_media_reset_cancel` clears it before the next call):
the worker's packet and page loops check it and return a stopped result.

`NativeTools` is the facade the app opens; it serializes calls over a
`MediaWorker`, whose bundle implementation is `IsolateWorker` (the isolate and
the `NativeLibrary` lookups). `NativeTools.over` takes any worker, so a test
drives ordering and cancel without a compiled shim; `NativeTools.openAt` opens
a shim at an explicit path, which the integration test uses against
`build/media/<host>`.
