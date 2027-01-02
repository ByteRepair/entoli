import "dart:async";
import "dart:ffi";
import "dart:io";
import "dart:math" show min;

import "package:ffi/ffi.dart";
import "package:flutter/services.dart" show MethodChannel;
import "package:path/path.dart" as p;
import "package:entoli_cloud/entoli_cloud.dart";
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/sync/cloud_board.dart";
import "package:entoli_core/model/model_budget.dart";
import "package:entoli_core/model/model_process.dart";
import "package:entoli_core/model/settings/settings_repo.dart";
import "package:entoli_core/model/agent_browser.dart";
import "package:entoli_core/model/app_update.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/assistant_launch.dart";
import "package:entoli_core/model/background_work.dart";
import "package:entoli_core/model/intent_action.dart";
import "package:entoli_core/model/file_watches.dart";
import "package:entoli_core/model/reminder_alarms.dart";
import "package:entoli_core/model/rootfs_store.dart";
import "package:entoli_core/model/secret_store.dart";
import "package:entoli_core/model/sync/lan_signaling.dart";
import "package:entoli_core/model/live_voice.dart";
import "package:entoli_core/model/voice.dart";
import "package:entoli_core/model/voice_model_store.dart";
import "package:entoli_core/model/config.dart";
import "package:entoli_paths/entoli_paths.dart" show appDirectories;
import "package:entoli_voice/entoli_voice.dart"
    show PlatformLiveDevices, openVoiceModelStore, platformVoice;
import "package:entoli_shell/entoli_shell.dart"
    show
        BundledTools,
        LocalShell,
        Terminal,
        environmentWithoutAppImage,
        openRootfsStore;
import "package:entoli_browser/entoli_browser.dart"
    show DesktopBrowser, HeliumDownload, WebViewBrowser;
export "package:entoli_shell/entoli_shell.dart"
    show
        captureLoginPath,
        deleteTree,
        deviceAbi,
        hostToolsDirIn,
        installBundledTools,
        readOnlyDirs;

import "../../data/download.dart" show startDownload;
import "../../data/local/android_assistant_launch.dart";
import "../../data/local/system_device_name.dart";
import "../../data/local/android_reminder_alarms.dart";
import "../../data/local/file_secret_store.dart";
import "../../data/local/ios_reminder_alarms.dart";
import "../../data/local/file_local_model_store.dart";
import "../../data/local/llama_engine.dart";
import "../../data/local/llama_server.dart";
import "../../data/local/local_engine.dart";
import "../../data/local/mlx_engine.dart";
import "../../data/local/model_format.dart";
import "../../data/local/prompt_cache.dart";
import "../../data/local/apple_fm.dart";
import "../../data/model_host/helper_process.dart";
import "../../data/model_host/model_process.dart";
import "../../data/local/intent_channel.dart";
import "../../data/local/io_file_watches.dart";
import "../../data/local/linux_reminder_alarms.dart";
import "../../data/local/macos_reminder_alarms.dart";
import "../../data/local/startup_tools.dart";
import "../../data/local/voice_memory.dart";
import "../../data/tls.dart" show tlsClient, tlsWebSocketChannel;
import "../l10n/translation.dart";
import "keyring_secret_store.dart";
import "signaling_server.dart";
import "update.dart";

AppUpdateHost createAppUpdateHost(String cacheDir) {
  final flavour = Platform.isLinux
      ? UpdateFlavour.linux
      : Platform.isMacOS
      ? UpdateFlavour.macos
      : Platform.isWindows
      ? UpdateFlavour.windows
      : null;
  return flavour == null
      ? const UnavailableAppUpdateHost()
      : DesktopUpdater(flavour: flavour, cacheDir: cacheDir);
}

/// The browser the agent drives: on the three desktops whatever Settings >
/// Agent Browser picked, under `<cache>/browser/`; on the phones the app's
/// own web views.
AgentBrowser createAgentBrowser(SettingsRepo settings, String cacheDir) {
  final dir = p.join(cacheDir, "browser");
  final embedded = HeliumDownload(dir, client: tlsClient);
  String? picked() => settings.app.agentBrowser;
  if (Platform.isAndroid || Platform.isIOS) {
    return WebViewBrowser(
      picked: picked,
      embedded: embedded,
      webViews: const MethodChannel("agent_chat/browser"),
    );
  }
  return DesktopBrowser(
    browserDir: dir,
    picked: picked,
    visible: () => settings.app.agentBrowserVisible,
    environment: environmentWithoutAppImage,
    embedded: embedded,
    idle: () => settings.app.agentBrowserIdle.duration,
  );
}

RootfsStore createRootfsStore(String cacheDir) =>
    openRootfsStore(cacheDir, startDownload());

/// Where the desktops keep the programs the app installs for the commands,
/// null on the phones, whose Linux has them.
String? toolsDir(String cacheDir) =>
    Platform.isLinux || Platform.isMacOS || Platform.isWindows
    ? p.join(cacheDir, "tools")
    : null;

/// gh and Python: the desktops' in [toolsDir], a phone's in the Linux that
/// [linuxDir] names. None on a trigger's wake, which quits when its turn is
/// done.
StartupTools createStartupTools(
  AppConfig config,
  String cacheDir, {
  required Terminal terminal,
  required String? loginPath,
  required String? Function() linuxDir,
  required BackgroundWork background,
}) {
  if (Platform.environment["ENTOLI_WAKE"] == "1") return const NoStartupTools();
  if (toolsDir(cacheDir) case final dir?) {
    return HostStartupTools(
      dir,
      path: loginPath ?? Platform.environment["PATH"] ?? "",
    );
  }
  final guest = terminal.cliGuest;
  if (guest == null) return const NoStartupTools();
  return GuestStartupTools(
    shell: terminal.shell,
    guest: guest,
    linuxDir: linuxDir,
    workspace: config.projectWorkspaceDir(),
    background: background,
  );
}

/// What runs downloaded models here: llama.cpp's server on Android's native
/// library directory (the one place an app may exec from) and the Linux
/// bundle's `lib/`, MLX on iOS and macOS where the handshake says the build
/// links it and the OS can run it. A machine's own llama.cpp is reached as a
/// provider instead.
Future<LocalEngine> createLocalEngine(String cacheDir) async {
  if (Platform.isIOS || Platform.isMacOS) {
    final probe = await _appleProbe();
    return probe != null && probe.mlx
        ? MlxEngine(
            FileLocalModelStore(
              p.join(cacheDir, "llm"),
              format: const MlxFormat(),
            ),
            _modelProcess,
            prompts: PromptCache(_kvCacheDir(cacheDir)),
            launch: probe.memory,
            memory: _appleMemory,
            budgetRequired: Platform.isIOS,
          )
        : const NoLocalEngine();
  }
  if (!Platform.isAndroid && !Platform.isLinux) return const NoLocalEngine();
  // Asked alongside the library directory rather than after it: on Android
  // both are a channel round trip, and this is on the way to the first frame.
  final memory = _ramMemory();
  final (String? libDir, String serverName) = Platform.isAndroid
      ? (await BundledTools.nativeLibraryDir(), "libllama-server.so")
      : (bundledLinuxLibDir(), "llama-server");
  if (libDir == null) return const NoLocalEngine(missingFromBuild: true);
  final server = p.join(libDir, serverName);
  if (!File(server).existsSync()) {
    return const NoLocalEngine(missingFromBuild: true);
  }
  final store = FileLocalModelStore(
    p.join(cacheDir, "llm"),
    format: const GgufFormat(),
  );
  final prompts = PromptCache(_kvCacheDir(cacheDir));
  return LlamaEngine(
    LlamaRuntime(
      LlamaBinaries(server: server, libDir: libDir),
      slotSaveDir: prompts.dir,
      fitLayers: !Platform.isAndroid,
    ),
    store,
    prompts: prompts,
    launch: await memory,
    // Android's RAM cannot change, so its launch reading stands.
    memory: Platform.isAndroid ? null : _ramMemory,
  );
}

/// Where both engines keep prompts — llama.cpp's `--slot-save-path` among
/// them: one join so the two cannot disagree.
String _kvCacheDir(String cacheDir) => p.join(cacheDir, "kv-cache");

/// What llama.cpp may have of this device: its RAM, asked of Android and read
/// off `/proc/meminfo` on Linux. Null where neither answers, which offers
/// every model.
Future<DeviceMemory?> _ramMemory() async => Platform.isAndroid
    ? androidMemoryOf(await BundledTools.totalMemory())
    : linuxMemoryOf(_readMeminfo());

/// Android's RAM, of which llama.cpp gets [ModelBudget.android]'s half.
DeviceMemory? androidMemoryOf(int? total) => total == null
    ? null
    : DeviceMemory(
        total: total,
        budget: ModelBudget.android(total),
        readings: [(label: Phrase((tr) => tr.models.ram), bytes: total)],
      );

/// Linux's RAM out of [meminfo], with what is still free beside it.
DeviceMemory? linuxMemoryOf(String? meminfo) {
  final total = linuxTotalMemory(meminfo);
  if (total == null) return null;
  final available = procBytes(meminfo, "MemAvailable");
  return DeviceMemory(
    total: total,
    budget: ModelBudget.linux(total),
    readings: [
      (label: Phrase((tr) => tr.models.ram), bytes: total),
      if (available != null)
        (label: Phrase((tr) => tr.settings.available), bytes: available),
    ],
  );
}

String? _readMeminfo() {
  try {
    return File("/proc/meminfo").readAsStringSync();
  } on FileSystemException {
    return null;
  }
}

/// `MemTotal` out of [meminfo], in bytes. Null where it is not there.
int? linuxTotalMemory(String? meminfo) => procBytes(meminfo, "MemTotal");

/// [AppleFm] where the device could carry Apple's on-device model; hardware
/// that never could is null, while a model merely not enabled yet keeps its
/// endpoint, since that can flip mid-session.
Future<AppleFm?> createAppleFm() async {
  final probe = await _appleProbe();
  return switch (probe?.reason) {
    null || "device-not-eligible" || "os" || "unanswered" => null,
    _ => AppleFm(probe!),
  };
}

/// The channel's handshake, asked once for both the Apple model and the MLX
/// engine: null on a platform with no channel to ask.
Future<AppleFmProbe?> _appleProbe() async => Platform.isIOS || Platform.isMacOS
    ? await (_appleHandshake ??= askAppleHandshake())
    : null;

Future<AppleFmProbe?>? _appleHandshake;

/// Whether the handshake was asked and failed.
Future<bool> appleHandshakeFailed() async =>
    identical(await _appleProbe(), AppleFmProbe.unanswered);

/// Waited on with no limit, Swift answering it on the spot. A failure is a
/// device with neither, for this launch: a pick naming one is passed by, not
/// cleared.
Future<AppleFmProbe?> askAppleHandshake() async {
  try {
    final answer = await appleChannel.invokeMethod<Object?>("handshake");
    final handshake = answer as Map<Object?, Object?>? ?? const {};
    return AppleFmProbe(
      handshake["reason"] as String? ?? "other",
      mlx: handshake["mlx"] as bool? ?? false,
      memory: appleMemoryOf(handshake["memory"], mac: Platform.isMacOS),
    );
  } catch (e) {
    logFailure("apple-fm", "handshake failed", e);
    return AppleFmProbe.unanswered;
  }
}

/// The channel's `memory` [answer]: Metal's working set, and on a phone what
/// the OS still lets the app grow by. A phone's binding limit is the one it
/// may not have said, so the reading is still shown, its budget unknown.
DeviceMemory? appleMemoryOf(Object? answer, {required bool mac}) {
  final memory = answer as Map<Object?, Object?>? ?? const {};
  final graphics = memory["workingSet"] as int?;
  final headroom = memory["available"] as int?;
  if (graphics == null) return null;
  final shown = (
    label: Phrase((tr) => tr.models.graphicsMemory),
    bytes: graphics,
  );
  if (mac || headroom == null) {
    return DeviceMemory(
      total: graphics,
      budget: mac ? ModelBudget.mac(graphics) : const ModelBudget.unknown(),
      readings: [shown],
    );
  }
  return DeviceMemory(
    total: min(graphics, headroom),
    budget: ModelBudget.phone(workingSet: graphics, available: headroom),
    readings: [
      shown,
      (label: Phrase((tr) => tr.models.appHeadroom), bytes: headroom),
    ],
  );
}

/// The handshake's readings asked again: the headroom moves as the app grows.
/// Null on a failure, so a missing reading leaves the models' own standing.
Future<DeviceMemory?> _appleMemory() async {
  try {
    final answer = await appleChannel
        .invokeMethod<Object?>("memory")
        .timeout(const Duration(seconds: 3));
    _memoryFailing = false;
    return appleMemoryOf(answer, mac: Platform.isMacOS);
  } catch (e) {
    // Polled every few seconds: a run of failures is one line.
    if (!_memoryFailing) logFailure("apple-fm", "memory reading failed", e);
    _memoryFailing = true;
    return null;
  }
}

bool _memoryFailing = false;

/// The bundle's `lib/` beside the running executable, the one its `$ORIGIN`
/// rpath resolves. Takes [executablePath] so a test can pin each shape.
String bundledLinuxLibDir({String? executablePath}) {
  final path = executablePath ?? Platform.resolvedExecutable;
  final dir = p.dirname(path);
  return p.basename(dir) == "lib" ? dir : p.join(dir, "lib");
}

/// Shortcuts' App Intents, on the two platforms that have them: the Apple
/// Runners answer `agent_chat/intents`, and nothing else does.
void listenForIntents(IntentRegistry registry) {
  if (Platform.isIOS || Platform.isMacOS) {
    unawaited(IntentChannel(registry).listen());
  }
}

AssistantLaunch createAssistantLaunch() => Platform.isAndroid
    ? AndroidAssistantLaunch()
    : const UnavailableAssistantLaunch();

/// AlarmManager on Android, launchd on macOS, local notifications on iOS, the
/// session bus on Linux. Windows has none, so reminders ride the app's timer.
Future<ReminderAlarms> createReminderAlarms() async {
  if (Platform.isAndroid) return AndroidReminderAlarms();
  if (Platform.isIOS) return IosReminderAlarms();
  if (Platform.isLinux) return connectLinuxReminderAlarms();
  // The data directory names the launchd jobs, so copies pointed at
  // different stores never share a namespace.
  if (Platform.isMacOS) return MacosReminderAlarms(await dataDir());
  return const UnavailableReminderAlarms();
}

FileWatches createFileWatches() => const IoFileWatches();

/// Where this platform keeps the app's data and cache, resolved once.
final _directories = appDirectories(home: LocalShell.machineHomeDir());

/// `$ENTOLI_CONFIG` if set, else where this platform keeps the app's data.
Future<String> dataDir() async =>
    processEnv("ENTOLI_CONFIG") ?? await _directories.data;

/// Where things that can be fetched again live: `$ENTOLI_CACHE` if set, else
/// the platform's cache directory.
Future<String> cacheDir() async =>
    processEnv("ENTOLI_CACHE") ?? await _directories.cache;

VoiceModelStore createVoiceModelStore(String cacheDir) =>
    openVoiceModelStore(cacheDir, startDownload());

/// Where this process's on-device models run, one for the process so MLX and
/// voice share it: a model host on macOS, where MLX's GPU work beside the
/// window starves the window's frames, and this process everywhere else. See
/// "The model host" in macos/AGENTS.md. Only an app bundle has an executable
/// to launch again, so a macOS process outside one runs them here too.
final ModelProcess _modelProcess = Platform.isMacOS && HelperProcess.canLaunch
    ? HelperModelProcess(HelperProcess.launch)
    : const InAppModelProcess();

LiveDevices createLiveDevices() => PlatformLiveDevices(
  dial: (endpoint, {protocols}) => tlsWebSocketChannel(
    endpoint,
    protocols: protocols,
    readyTimeout: const Duration(seconds: 15),
  ),
);

/// Only an iPhone ends an app for the memory it holds, so only there is a
/// voice start held to the text models already loaded.
VoiceMemory? createVoiceMemory(LocalEngine engine) =>
    Platform.isIOS ? VoiceMemory(engine) : null;

Voice createVoice(VoiceModelStore store, String cacheDir, VoiceMemory? memory) {
  final voice = platformVoice(
    store,
    cacheDir,
    _modelProcess,
    mlx: () async => (await _appleProbe())?.mlx ?? false,
  );
  return memory == null ? voice : MemoryCheckedVoice(voice, memory);
}

/// The process's environment. The Dart VM's iOS build leaves
/// `Platform.environment` empty, so a launch variable never reached a
/// provider's `apiKeyEnv` there; libc's `getenv` reads the real one.
String? processEnv(String name) =>
    Platform.isIOS ? _getenv(name) : Platform.environment[name];

final _libcGetenv = DynamicLibrary.process()
    .lookupFunction<
      Pointer<Utf8> Function(Pointer<Utf8>),
      Pointer<Utf8> Function(Pointer<Utf8>)
    >("getenv");

String? _getenv(String name) {
  final key = name.toNativeUtf8();
  try {
    final value = _libcGetenv(key);
    return value == nullptr ? null : value.toDartString();
  } finally {
    malloc.free(key);
  }
}

/// The desktop keyring where a Secret Service answers, else the plain file.
/// Only Linux has a Secret Service to ask.
SecretStore createSecretStore(AppConfig config) => Platform.isLinux
    ? KeyringSecretStore(FileSecretStore(config))
    : FileSecretStore(config);

/// The user's iCloud, on an Apple build signed for it.
Future<CloudBoard?> createCloudBoard() async =>
    Platform.isIOS || Platform.isMacOS ? await openCloudBoard() : null;

LanSignaling? createLanSignaling() => SignalingServer();

/// What this machine calls itself, for the sync device name. A phone's
/// `localHostname` is "localhost", so the system device name is read instead.
Future<String?> deviceHostname() async {
  if (Platform.isAndroid || Platform.isIOS) return SystemDeviceName.read();
  try {
    final name = Platform.localHostname.trim();
    // A machine with no hostname of its own answers localhost.
    return name.isEmpty || name == "localhost" ? null : name;
  } catch (_) {
    return null;
  }
}
