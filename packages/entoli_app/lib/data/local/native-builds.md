# Local native build notes

See `AGENTS.md` and `native.md` for how models run.

## How the server is built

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

**arm64 only, and that is a size decision — on Android.** The server and its
libraries are about 50 MB stripped — the Vulkan backend's `libggml-vulkan.so`
is 21 MB of that and the seven CPU variants 7 — and three ABIs of it would be
most of what a phone downloads. It is most of why the release APK is split per
ABI: see "Releasing". Nothing is lost: a 32-bit phone cannot map a two-gigabyte
model at all, and x86_64 Android is an emulator. A build without it gets a
`NoLocalEngine`. On Android and Linux, which build one, the settings page says
the build ran without `tool/linux/build-llama.sh`, a build fault in the sense a
missing proot is. Everywhere else there is never a server to miss, so the
section is not drawn, and the On-device category itself is hidden where there
is no voice catalog to download either (`SettingsCategory.offered`): iOS.

**Linux carries the same server, built natively.** `tool/linux/build-llama.sh`
builds the pinned release for the host — the same cmake choices the Android
build makes, minus the NDK's: no toolchain file, and `GGML_NATIVE=OFF` so this
machine's `-march` stays out of a distributed binary. That flag alone is a
fixed AVX2 floor, not dispatch; `GGML_CPU_ALL_VARIANTS` is what builds one CPU
backend per x86 level, x64 to AMX, so a pre-Haswell machine starts and an
AVX-512 or VNNI one uses them. The backends are CPU and Vulkan, the Android
build minus the NPU, and `GGML_BACKEND_DL` keeps them loadable-at-runtime so a
machine with no usable Vulkan driver runs the CPU rather than failing.
`linux/CMakeLists.txt` installs the staged output into the bundle's `lib/`,
which is where `createLocalEngine` looks for it beside the executable — so a
build without the script still builds, and says what it is missing rather than
pretending. The server is started under `setpriv --pdeathsig TERM` where
`setpriv` is on `PATH`, so a crashed or killed app does not leave it holding
the model's memory; the death signal follows the spawning thread, which is the
root isolate's and lives as long as the app. The desktop judgement the first
version recorded — that Ollama and LM Studio are the better answer there —
stands for a machine that has one installed; what changed is that a machine
with nothing on it now has the zero-setup option a phone always had, the same
catalog and the same flow.
