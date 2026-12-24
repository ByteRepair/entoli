# Local native engine notes

See `AGENTS.md` and `models.md` for how models run.

## What the NPU actually is

The honest answer is narrower than the word. ggml has one NPU backend,
`ggml-hexagon`, and it is Qualcomm's Hexagon on Snapdragon with HTP v73 and
later — everything else a phone calls an NPU (MediaTek's APU, Samsung's, Google's
Tensor) has no backend in llama.cpp at all, and Android's own NNAPI, which
would have covered them, was deprecated in Android 15 and never had one either.
The rest of what can be offloaded is a GPU, and **that is what most phones
actually have** — a Pixel's Mali, a Galaxy's, a MediaTek device's — since
Hexagon is Snapdragon alone. So the build carries the **Vulkan** backend too,
and unlike the NPU's it is not opt-in: everything it needs is in the NDK, so it
costs a `libggml-vulkan.so` in the APK and nothing at setup. That library is not
small — 21 MB of embedded SPIR-V, close to the rest of llama.cpp put together —
which is the price of the one accelerator a non-Snapdragon phone can reach.
`build.sh` builds it against Vulkan 1.1, which is Android 9's (API 28): the
backend calls 1.1 entry points directly, so on an API 26 or 27 phone the library
fails to load and `GGML_BACKEND_DL` drops it to the CPU, which is honest, there
being no 1.1 there to offload to. It is Adreno and Mali and everything else with
a Vulkan 1.1 driver; OpenCL on Adreno would be faster on that vendor but is a
second backend to carry, and Vulkan is the one that covers all of them.

So the design does not name the NPU anywhere. `LlamaServer.devices` runs the
server with `--list-devices` and offers whatever it says it found; the settings
page labels each by the kind read off its name, and a phone with nothing is told
so rather than being offered a dropdown of one.

**And nobody has to pick.** The device setting defaults to null, which is *auto*,
and `resolveLocalDevice` turns auto into the best accelerator the server found —
an NPU over a GPU, and either over the CPU — at the moment a model is served.
The CPU used to be that default, and on a phone with an accelerator it is the
slow option that looks hung, so a turn now offloads by itself. The picker keeps
a CPU entry below the accelerators, mapped to `LocalDevice.cpu` rather than null,
for the one who wants to rule the accelerator out; ggml never names a real
device that, so the two do not collide. The probe is memoised in the pool —
`--list-devices` spawns the server, and what a phone has cannot change while the
app runs — and resolved before the running-server check, so auto compares the
device actually used and not the word. Which backends a build carried
is the build's business and which of them find hardware is the phone's, and only
the binary knows both.

What auto is *not* is measured. It is a two-tier preference — an NPU before a
GPU, the first of a kind otherwise — with no benchmark behind it and nothing
comparing either against the CPU. That is worth being honest about rather than
fixing with a timing run nobody asked for, so the running row on the settings
page draws the device the model actually ended up on. `LocalLlmState.device`
carries it in the picker's vocabulary rather than llama.cpp's, which is what
keeps `noDevice` out of the UI.

**The CPU is a device to name, not a flag to leave out.** `resolveLocalDevice`
answers `none` for it — llama.cpp's own word — and `-dev none` is passed like any
other device. Omitting `-dev` is *auto* down in llama.cpp, which is not the same
auto as ours: it builds a device list out of every GPU it can see, and `-ngl`
defaults to auto, which on a phone fits every layer. So a picker set to CPU on
a phone with a Vulkan driver used to run entirely on the GPU — the model was as
slow as ever, the UI stuttered because the compositor was sharing the GPU with
it, and the CPU
cores slider moved nothing, since there was nothing on the CPU to move.

What the Hexagon backend does *not* need is a signature. It enables an unsigned
process domain itself on the DSP, so an ordinary APK can drive the NPU — the
thing that would otherwise have made this a Qualcomm-partners feature. What it
does need is Hexagon SDK 6.6 or later at **build** time. `tool/android/setup.sh`
fetches it — Qualcomm's own route wants a package manager installed on the host,
so this is the Community Edition repackaging llama.cpp's own CI builds in, pinned
by SHA-256 in `versions.sh` — and `build.sh` picks it up from where that leaves
it. CI fetches it as well, so what a release ships is what a local build makes.
Nothing else changes when it is there: the backend arrives as two more
`libggml-*.so` and is found the way the CPU's is.

It also decides the catalog. The Hexagon backend repacks **Q4_0, Q8_0 and
MXFP4** and nothing else, so every entry in `local_model.dart` is Q4_0 — a
K-quant is a model that quietly runs on the CPU on the one device that has an
NPU to run it on.

## Where it lives, and what it costs

The binaries are in the native library directory, and for the reason git and
proot are: it is the only place an app targeting a modern Android may execute a
file from. Here that directory is load-bearing twice over, because the DSP's own
half of the Hexagon backend is resolved out of it too — `ADSP_LIBRARY_PATH` is
set to the same string as `LD_LIBRARY_PATH`, whether or not this build carried a
Hexagon backend, since the answer is the same directory either way and a build
that grows one should not also have to grow a line here. `LD_LIBRARY_PATH` is
not optional: the server is exec'd by path with no rpath in it, so libllama and
the backends beside it are found through that and nothing else.

**The CPU backend is built once per ARM feature set**
(`GGML_CPU_ALL_VARIANTS`), and ggml loads the best one the phone reports. It is
the difference between a model that answers and one that looks hung.
Cross-compiling, ggml appends no `-march` of its own, and the NDK's arm64
default is baseline armv8-a — which defines neither `__ARM_FEATURE_DOTPROD` nor
`__ARM_FEATURE_FP16_VECTOR_ARITHMETIC`. Both are what every Q4_0 fast path in
ggml is `#if`'d on: the whole of its ARM repack file, and the gemv and gemm in
its quants. The catalog is Q4_0 throughout for the NPU's sake, so a baseline
build runs the one format it accelerates down the one path it does not, and
prompt processing is minutes rather than seconds. One fixed floor cannot be
right for every phone: dotprod is 2018, i8mm (the int8 matrix multiply the Q4_0
repack's gemm runs on) is 2022, and a phone below the floor does not run slowly
but dies on an illegal instruction. ggml's Android list runs from armv8.0 to
SME, each a `libggml-cpu-android_<variant>.so` beside the other backends, found
the way they are.

**The little cores are left out of the thread count.** llama.cpp's own default
is every physical core, which on a phone is wrong in a way it is not on a
desktop: the cores are not alike and ggml's threadpool moves at its slowest
thread's pace, so a little core holds up every big one beside it. `bigCoreCount`
ranks them by what the kernel says each one's ceiling is and takes everything
more than a tenth above the floor — the tenth because AMD's preferred-core
ranking gives one tier ceilings a few percent apart, where a phone's little
cluster and a laptop's E-cores are much further down. `cpuCeilings` counts a
physical core once, skipping hyperthread siblings: two threads on one core's
math units are slower than one, and without it a laptop's P-cores were counted
twice. On an i7-1360P (4 P-cores with SMT, 8 E-cores) that is 4, which is also
what llama.cpp's own x86 default picks; on a phone, which has no SMT, it is the
big and mid cores. A machine of one tier gets all of them, and one the kernel
will not answer for passes no `-t` at all and leaves the choice where it was.

**How many layers go to the GPU differs by platform.** A phone takes `-ngl 999`:
its GPU and NPU address the RAM the weights are already in, so there is nothing
to run out of. A laptop's discrete GPU has memory of its own, and every layer
of a model larger than it is a load that fails. There `-ngl` is left out and
llama.cpp's `--fit` splits the layers against what the card has free, which an
explicit `-ngl` would turn off. It sizes nothing else, since `-c` is always
given. `LlamaRuntime(fitLayers:)` is the switch, on everywhere but Android.

**arm64 only, and that is a size decision — on Android.** The server and its
libraries are about 50 MB stripped — the Vulkan backend's `libggml-vulkan.so`
is 21 MB of that and the seven CPU variants 7 — and three ABIs of it would be
most of what a phone downloads. It is most of why the release APK is split per ABI: see
"Releasing". Nothing is lost: a 32-bit phone cannot map a two-gigabyte model
at all, and x86_64 Android is an emulator. A build without it gets a
`NoLocalEngine`. On Android and Linux, which build one, the settings
page says the build ran without `tool/linux/build-llama.sh`, a build fault in
the sense a missing proot is. Everywhere else there is never a server to miss,
so the section is not drawn, and the On-device category itself is hidden where
there is no voice catalog to download either (`SettingsCategory.offered`): iOS.

**Linux carries the same server, built natively.** `tool/linux/build-llama.sh`
builds the pinned release for the host — the same cmake choices the Android
build makes, minus the NDK's: no toolchain file, and `GGML_NATIVE=OFF` so this
machine's `-march` stays out of a distributed binary. That flag alone is a
fixed AVX2 floor, not dispatch; `GGML_CPU_ALL_VARIANTS` is what builds one CPU
backend per x86 level, x64 to AMX, so a pre-Haswell machine starts and an
AVX-512 or VNNI one uses them. The backends are CPU and Vulkan, the Android
build minus the NPU, and `GGML_BACKEND_DL` keeps them loadable-at-runtime so a
machine with no
usable Vulkan driver runs the CPU rather than failing. `linux/CMakeLists.txt`
installs the staged output into the bundle's `lib/`, which is where
`createLocalEngine` looks for it beside the executable — so a build without the
script still builds, and says what it is missing rather than pretending. The
server is started under `setpriv --pdeathsig TERM` where `setpriv` is on
`PATH`, so a crashed or killed app does not leave it holding the model's
memory; the death signal follows the spawning thread, which is the root
isolate's and lives as long as the app. The
desktop judgement the first version recorded — that Ollama and LM Studio are
the better answer there — stands for a machine that has one installed; what
changed is that a machine with nothing on it now has the zero-setup option a
phone always had, the same catalog and the same flow.

The weights go to `<cacheDir>/llm/<id>/model.gguf` with a `.complete` marker
written last, beside the voice models and a downloaded Linux and outside the
data directory for the same two reasons: `backup.dart` zips that directory whole
and a restore *replaces* it, so a model in there would be a gigabyte in every
export and a deletion on every restore.

`FileLocalModelStore` is `FileRootfsStore` without the unpacking: a `DownloadRun`
and, after it, the checksum where there is one, the header read, and the record.
A text model and a voice model are both an `Installable`
(`packages/entoli_core/lib/model/installable.dart`), bound to its store by
`InstallableLocalModel` or `InstallableVoiceModel`, so one `ModelDownloads`
queue fetches either and one `ModelDownloadTile` draws either — see "A catalog
of things to download". A text model's facts are the file's own once it is on
disk.

Where it parts company with the other two is that the list is the disk's, not
the catalog's: `downloadedSync()` reads the records once and is kept in step by
`install` and `delete`, and `delete` takes an id so that anything on disk can
be removed. The settings page draws the catalog, then a row for each model
added by link this session until it lands, then every other downloaded model,
delete and nothing else.

It is the third catalog and by far the largest — a couple of gigabytes where a
rootfs is four megabytes — which is what makes the notification's own throttle in
`Downloads._publish` matter here rather than being a nicety.

**The server is bound to 127.0.0.1 and given a key generated per launch.** Every
app on the device can reach the loopback address, so without one any of them
could spend this model's battery. The key is never written down — it lives in
the running `LlamaServer` and in the provider config it hands the registry, and
both go when the server does.
