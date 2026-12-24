import "dart:async";
import "dart:convert";
import "dart:io";
import "dart:math";

import "package:http/http.dart" as http;
import "package:path/path.dart" as p;
import "package:entoli_core/model/local_llm.dart";
import "package:entoli_core/model/local_model.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/agent/llm/llm_client.dart";
import "package:entoli_core/agent/llm/openai_client.dart";

import "../random_token.dart";
import "local_instance.dart";

/// What is bundled to run a model with: llama.cpp's server, and the directory
/// its libraries and the NPU's own are in.
///
/// It is the native library directory — the only place an app targeting a
/// modern Android may execute a file from, the same rule that puts git and
/// proot there — where the CPU backends are found by the dynamic linker and
/// Hexagon's DSP skeletons by fastRPC. See "Bundled tools" in
/// `packages/entoli_shell/lib/AGENTS.md`.
class LlamaBinaries {
  const LlamaBinaries({required this.server, required this.libDir});

  final String server;
  final String libDir;

  /// What every invocation of [server] needs, serving or probing alike: kept
  /// here so a third variable cannot land on one path and not the other.
  Map<String, String> get environment => {
    // The server is exec'd by path, so the linker has nothing else to go on:
    // libllama and every `libggml-*.so` beside it are found through this.
    "LD_LIBRARY_PATH": libDir,
    // Where fastRPC looks for the DSP-side half of the Hexagon backend, set
    // whether or not this build carried one.
    "ADSP_LIBRARY_PATH": libDir,
  };
}

/// How the server is invoked, and the environment that finds everything it
/// loads. Pure over paths, like `prootDriver`, so the part of this feature
/// that decides can be pinned by a test with no Android on the machine.
({List<String> command, Map<String, String> environment}) llamaLaunch({
  required LlamaBinaries binaries,
  required DownloadedModel model,
  required LocalLoad load,
  required int port,
  required String apiKey,
  String? slotSavePath,
  bool fitLayers = false,
}) => (
  command: [
    binaries.server,
    "-m", model.file,
    // Loopback only: anything else would put an unauthenticated model server
    // on the phone's network.
    "--host", "127.0.0.1",
    "--port", "$port",
    // Every app on the device can reach loopback, so the per-launch key is
    // not ceremony.
    "--api-key", apiKey,
    // What the picker offers and a chat's `meta.json` pins, not the file
    // name the weights arrived under.
    "-a", model.id,
    // Always passed: llama.cpp's own `--fit` would otherwise size this
    // against the phone's whole RAM, since the CPU backend reports every page
    // as free. See "How much context" in AGENTS.md.
    "-c", "${load.contextLength}",
    // One slot, since the disk cache is `/slots/0`'s, and no 8 GiB RAM
    // prompt cache beside it. See "That `/slots/0` is why the server has
    // one slot" in `packages/entoli_app/lib/data/local/prompt-cache.md`.
    "-np", "1",
    "--cache-ram", "0",
    // The chat template as the publisher wrote it, which is what turns a
    // small model's tool call into an OpenAI one. Without it the agent's tools
    // reach a model that has never been told they exist.
    "--jinja",
    "--no-webui",
    // Null is llama.cpp's own answer, which is every physical core.
    if (load.threads case final threads?) ...["-t", "$threads"],
    // Where the slot dumps go, and — with it — quantised KV: q8_0 is
    // near-lossless but a change to generation, so a cache turned off gets
    // f16. The quant is part of the cache's namespace, so f16 and q8_0 dumps
    // are never mixed. See "Persisting the KV cache to disk" in AGENTS.md.
    if (slotSavePath != null) ...[
      "--slot-save-path",
      slotSavePath,
      "-ctk",
      "q8_0",
      "-ctv",
      "q8_0",
    ],
    // Always named, [noDevice] included. See "The CPU is a device to name"
    // in `packages/entoli_app/lib/data/local/native.md`.
    "-dev", load.device ?? noDevice,
    // Every layer on a phone, whose accelerators share the RAM the weights
    // are in; `--fit`'s split on a laptop. See "How many layers go to the
    // GPU" in `packages/entoli_app/lib/data/local/native.md`.
    if (load.device != noDevice && !fitLayers) ...["-ngl", "999"],
  ],
  environment: binaries.environment,
);

/// llama.cpp's own name for offloading nothing, which is the CPU. It has to be
/// passed rather than left out: no `-dev` at all is *auto* down there, and auto
/// is every GPU the phone has.
const noDevice = "none";

/// Which device a turn offloads to, given what the user chose and what the
/// phone turned out to have.
///
/// A null choice is *auto*: the best accelerator the server found, an NPU over
/// a GPU and either over the CPU. [LocalDevice.cpu] is how the picker says
/// "the CPU even so"; anything else names a device outright, and a device
/// since gone is llama.cpp's to complain about.
String resolveLocalDevice(String? chosen, List<LocalDevice> found) {
  if (chosen == LocalDevice.cpu) return noDevice;
  if (chosen != null) return chosen;
  return bestAccelerator(found)?.name ?? noDevice;
}

/// The accelerator to prefer when nothing was picked: an NPU before a GPU,
/// since on the one phone that reports both the NPU is faster. Null where the
/// server found none, which is the CPU and no worse than picking.
LocalDevice? bestAccelerator(List<LocalDevice> found) {
  for (final kind in [LocalCompute.npu, LocalCompute.gpu]) {
    for (final device in found) {
      if (device.compute == kind) return device;
    }
  }
  return null;
}

/// The answer for this machine, read once: the cores do not change while the
/// process lives, and the callers would otherwise read eight files again on
/// the first frame and on every settings restart.
final int? _bigCores = bigCoreCount(cpuCeilings());

/// How many cores are worth running on, given what the kernel says each one's
/// ceiling is.
///
/// llama.cpp's own answer is every physical core, and on a phone that is wrong:
/// the cores are not alike, and ggml's threadpool moves at its slowest thread's
/// pace, so a little core holds up every big one it was scheduled beside. The
/// little cluster is at the lowest ceiling; everything clearly above it — by
/// a tenth, since AMD's preferred-core ranking varies within a tier — is what
/// to run on. A machine of one tier, or one the kernel would not answer for,
/// gets all of them.
int? bigCoreCount(List<int> ceilings) {
  if (ceilings.isEmpty) return null;
  final floor = ceilings.reduce(min) * 1.1;
  final big = ceilings.where((each) => each > floor).length;
  return big == 0 ? ceilings.length : big;
}

/// What the kernel says each core's ceiling is, out of Linux's `cpufreq`, in
/// whatever unit it uses since only the ordering is read. One entry per
/// physical core: a hyperthread sibling is skipped.
///
/// Only reached from [LlamaRuntime], on Android and Linux; elsewhere the files
/// are missing and the list is empty. Every core has to answer or none of them
/// do, since half a list read as a whole one is a big cluster of the wrong
/// size.
List<int> cpuCeilings({String root = "/sys/devices/system/cpu", int? cpus}) {
  final ceilings = <int>[];
  for (var cpu = 0; cpu < (cpus ?? Platform.numberOfProcessors); cpu++) {
    final file = File("$root/cpu$cpu/cpufreq/cpuinfo_max_freq");
    final value = file.existsSync()
        ? int.tryParse(file.readAsStringSync().trim())
        : null;
    if (value == null) return const [];
    if (_firstSibling(root, cpu) == cpu) ceilings.add(value);
  }
  return ceilings;
}

/// The lowest-numbered CPU sharing [cpu]'s core, out of a list like `0-1` or
/// `0,8`. A kernel that does not say is a core of its own.
int _firstSibling(String root, int cpu) {
  final file = File("$root/cpu$cpu/topology/thread_siblings_list");
  if (!file.existsSync()) return cpu;
  final first = file.readAsStringSync().trim().split(_listSeparator).first;
  return int.tryParse(first) ?? cpu;
}

final _listSeparator = RegExp("[,-]");

/// llama.cpp's servers, running beside the app on the loopback address, one
/// process per model; which are loaded is [Residency]'s, and what a device and
/// a thread count mean to it is here.
class LlamaRuntime extends LocalRuntime {
  LlamaRuntime(this._binaries, {this._slotSaveDir, this._fitLayers = false});

  /// Whether llama.cpp sizes the GPU layers itself — a laptop, whose GPU may
  /// have less memory than the model — rather than taking all of them, as a
  /// phone's shared memory can. See [llamaLaunch].
  final bool _fitLayers;

  /// Never null: `createLocalEngine` answers with `NoLocalEngine` where this
  /// build shipped no server, so a runtime that exists has one.
  final LlamaBinaries _binaries;

  /// Where the server writes and reads its slot files — the prompt cache's
  /// directory — or null where this build keeps none; the file's name carries
  /// the namespace.
  final String? _slotSaveDir;

  /// The device probe, run once: what the phone has cannot change while the
  /// process lives, and [resolve] reads it on every auto turn.
  Future<List<LocalDevice>>? _deviceProbe;

  static final _controls = LocalControl.values.toSet();

  @override
  Set<LocalControl> get controls => _controls;

  /// llama.cpp sizes its KV cache at startup and maps the weights, so the
  /// context is the setting or the model's default: a gigabyte of cache at
  /// what one token costs it.
  @override
  MemoryPlan plan(DownloadedModel model, LocalOptions options) =>
      FixedContextPlan(options.contextLength ?? model.defaultContext);

  @override
  int? get maxThreads => _bigCores ?? Platform.numberOfProcessors;

  @override
  Future<List<LocalDevice>> devices() => _deviceProbe ??= _probeDevices();

  Future<List<LocalDevice>> _probeDevices() async {
    try {
      final result = await Process.run(_binaries.server, const [
        "--list-devices",
      ], environment: _binaries.environment);
      return parseDevices("${result.stdout}");
    } on ProcessException catch (e) {
      logFailure("llama", "device probe failed", e.message);
      return const [];
    }
  }

  /// Auto by default: only auto reads the device list, and probing it spawns
  /// the server, so a named device or the CPU chosen outright skips it.
  /// Resolved before [Residency] compares, so it compares the device actually
  /// used.
  @override
  Future<LocalLoad> resolve(DownloadedModel model, LocalOptions options) async {
    final device = resolveLocalDevice(
      options.device,
      options.device == null ? await devices() : const [],
    );
    return LocalLoad(
      memory: plan(model, options),
      device: device,
      threads: options.threads ?? _bigCores,
      // Only where there is somewhere to write them: a build with no cache
      // directory serves f16 whatever the setting says.
      keepsPrompts: options.keepsPrompts && _slotSaveDir != null,
    );
  }

  @override
  LocalInstance create(
    DownloadedModel model,
    LocalLoad load, {
    required void Function() onChange,
  }) => LlamaInstance(
    model,
    load,
    binaries: _binaries,
    fitLayers: _fitLayers,
    slotSavePath: load.keepsPrompts ? _slotSaveDir : null,
    onChange: onChange,
  );
}

/// One model, one process: a llama.cpp server on a port of its own, reached
/// with the `/chat/completions` shape [OpenAiClient] speaks — tool calls
/// included, which is what the server is for.
class LlamaInstance extends LocalInstance {
  LlamaInstance(
    super.model,
    super.load, {
    required this._binaries,
    required this._fitLayers,
    required this.slotSavePath,
    required super.onChange,
  });

  final LlamaBinaries _binaries;
  final bool _fitLayers;

  /// Where the server writes slot files, or null where it keeps none.
  final String? slotSavePath;

  final _http = http.Client();

  /// One client for the server's life, made once it answers.
  OpenAiClient? _client;

  Process? _process;

  /// Where this one is and what it will answer to; null means it has not been
  /// spawned yet.
  ({int port, String key})? _at;

  /// The tail of what the server said: the one failure that matters — a model
  /// that does not fit — is reported there and nowhere else.
  final _log = <String>[];

  static const _logLines = 40;

  /// In the picker's word rather than llama.cpp's: [noDevice] is a flag value
  /// and the settings page reads this.
  @override
  String? get deviceLabel =>
      load.device == noDevice ? LocalDevice.cpu : load.device;

  /// The fixed KV quant llama.cpp runs with when caching is on, named so that
  /// turning the cache off (f16) and on again cannot cross-load a file.
  @override
  String get stateFormat => "q8";

  /// Asks for llama.cpp's `prompt_progress`, which turns a minute of reading
  /// the prompt into something the chat can draw; a hosted provider would
  /// reject the field, which is why it rides on this client.
  @override
  Stream<LlmChunk> generate(
    List<LlmMessage> messages, {
    List<LlmTool> tools = const [],
    double? temperature,
    String? reasoningEffort,
    LlmOutputLimit outputLimit = const LlmOutputLimit(),
  }) =>
      (_client ??= OpenAiClient(
        baseUrl: Uri.parse("http://127.0.0.1:${_at!.port}/v1"),
        apiKey: _at!.key,
        returnProgress: true,
      )).stream(
        messages,
        model: model.id,
        tools: tools,
        temperature: temperature,
        reasoningEffort: reasoningEffort,
        outputLimit: outputLimit,
      );

  /// The server's resident memory: one process per model, so all of it is
  /// this model's.
  @override
  Future<LocalUsage?> usage() async {
    final process = _process;
    if (process == null) return null;
    try {
      final status = await File("/proc/${process.pid}/status").readAsString();
      final bytes = residentBytes(status);
      return bytes == null ? null : LocalUsage(bytes: bytes);
    } on FileSystemException {
      return null;
    }
  }

  @override
  Future<bool> saveState(String path) => _slot("save", path);

  @override
  Future<bool> restoreState(String path) => _slot("restore", path);

  /// The server's slot save and restore: one slot (`-np 1`), so `/slots/0` is
  /// the state every turn ran in; `--slot-save-path` is the prompt cache's
  /// directory.
  Future<bool> _slot(String action, String path) async {
    final at = _at;
    if (at == null || slotSavePath == null) return false;
    try {
      final response = await _http
          .post(
            Uri.parse("http://127.0.0.1:${at.port}/slots/0?action=$action"),
            headers: {
              "content-type": "application/json",
              "authorization": "Bearer ${at.key}",
            },
            body: jsonEncode({"filename": p.basename(path)}),
          )
          .timeout(const Duration(seconds: 30));
      final ok = response.statusCode == 200;
      // A build without slot save/restore answers 501, and a restore the
      // weights cannot read fails too: both are a miss to fall back from, not
      // a turn to break.
      if (!ok) logFailure("kv-cache", "$action refused", response.statusCode);
      return ok;
    } catch (_) {
      return false;
    }
  }

  /// `setpriv --pdeathsig` has the kernel stop the server when the app dies,
  /// which a crash or a SIGKILL otherwise leaves holding the model's memory;
  /// it fires with the spawning thread, here the root isolate's UI thread.
  /// Linux only.
  static final List<String> _deathTie = () {
    if (!Platform.isLinux) return const <String>[];
    for (final dir in (Platform.environment["PATH"] ?? "").split(":")) {
      if (dir.isEmpty) continue;
      final setpriv = "$dir/setpriv";
      if (File(setpriv).existsSync()) return [setpriv, "--pdeathsig", "TERM"];
    }
    return const <String>[];
  }();

  @override
  void start() => unawaited(_spawn());

  Future<void> _spawn() async {
    // Asked of the OS rather than picked: a fixed port may already be another
    // app's, and the failure that gives is the server exiting a second after
    // it started.
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final at = (port: socket.port, key: randomToken(16));
    await socket.close();
    _at = at;

    final launch = llamaLaunch(
      binaries: _binaries,
      model: model,
      load: load,
      port: at.port,
      apiKey: at.key,
      slotSavePath: slotSavePath,
      fitLayers: _fitLayers,
    );

    try {
      final command = [..._deathTie, ...launch.command];
      final process = await Process.start(
        command.first,
        command.sublist(1),
        environment: launch.environment,
      );
      _process = process;
      // Both pipes, and interleaved: the server writes its progress to one and
      // its complaints to the other, and which is which has changed between
      // releases.
      for (final stream in [process.stdout, process.stderr]) {
        stream
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .listen(_say);
      }
      // Named rather than read off the field when it fires: by then the field
      // may hold nothing, and reporting this exit against it would fail a
      // model loading perfectly well.
      unawaited(process.exitCode.then((code) => _exited(process, code)));
      unawaited(_waitForHealth(at));
    } on ProcessException catch (e) {
      markFailed(e.message);
    }
  }

  /// The process is let go of before the kill, so the exit handler does not
  /// report a failure for a server that was asked to go.
  @override
  Future<void> unload() async {
    final process = _process;
    _process = null;
    _client?.close();
    _http.close();
    if (process == null) return;
    process.kill(ProcessSignal.sigterm);
    await process.exitCode.timeout(
      const Duration(seconds: 5),
      onTimeout: () {
        process.kill(ProcessSignal.sigkill);
        return -1;
      },
    );
  }

  /// Polled rather than watched for a line, since what the server prints when
  /// it is up is not part of any contract and its `/health` is.
  Future<void> _waitForHealth(({int port, String key}) at) async {
    final client = http.Client();
    try {
      while (state.phase == LocalLlmPhase.starting && _process != null) {
        try {
          final response = await client
              .get(
                Uri.parse("http://127.0.0.1:${at.port}/health"),
                headers: {"Authorization": "Bearer ${at.key}"},
              )
              .timeout(const Duration(seconds: 5));
          if (response.statusCode == 200) {
            markReady();
            return;
          }
        } catch (_) {
          // Not up yet, which for the first few seconds is every answer there
          // is: the socket is not listening until the model has been read.
        }
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
    } finally {
      client.close();
    }
  }

  void _say(String line) {
    _log.add(line);
    if (_log.length > _logLines) _log.removeAt(0);
    logDetail("llama", () => "${model.id}: $line");
  }

  void _exited(Process process, int code) {
    // Asked to stop, or already gone: [unload] has let it go.
    if (!identical(_process, process)) return;
    _process = null;
    markFailed(
      _log.isEmpty ? "The model server exited ($code)." : _log.join("\n"),
    );
  }
}

/// `VmRSS` out of a `/proc/<pid>/status`, in bytes.
int? residentBytes(String status) => procBytes(status, "VmRSS");

/// The `kB` line [field] of a `/proc` file's [text], in bytes. Null where it
/// is not there.
int? procBytes(String? text, String field) {
  final match = RegExp(
    "^$field:\\s+(\\d+) kB",
    multiLine: true,
  ).firstMatch(text ?? "");
  return match == null ? null : int.parse(match.group(1)!) * 1024;
}

/// What `--list-devices` printed. Accelerators only — ggml leaves the CPU out
/// of that list, since it is what runs when nothing is offloaded.
///
/// Liberal on purpose: a line it cannot read is skipped, since what is at
/// stake is one entry in a dropdown and the format is a `printf` in somebody
/// else's repository.
List<LocalDevice> parseDevices(String output) {
  final line = RegExp(r"^\s+(\S+):\s+(.*?)(?:\s+\((\d+) MiB[^)]*\))?\s*$");
  final devices = <LocalDevice>[];
  for (final text in const LineSplitter().convert(output)) {
    if (text.trimLeft().startsWith("(none)")) continue;
    final match = line.firstMatch(text);
    if (match == null) continue;
    final name = match.group(1)!;
    final total = int.tryParse(match.group(3) ?? "");
    devices.add(
      LocalDevice(
        name: name,
        description: match.group(2)!.trim(),
        compute: LocalDevice.computeOf(name),
        totalBytes: total == null ? null : total * 1024 * 1024,
      ),
    );
  }
  return devices;
}
