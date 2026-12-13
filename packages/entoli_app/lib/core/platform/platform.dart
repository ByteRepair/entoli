import "dart:convert";

import "package:flutter/services.dart" show rootBundle;
import "package:entoli_core/store/file_chat_store.dart";
import "package:entoli_core/model/agent_browser.dart";
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/app_secrets.dart";
import "package:entoli_core/model/background_work.dart";
import "package:entoli_core/model/chat_store.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/prompt_library.dart";
import "package:entoli_core/model/trigger_manager.dart"
    show TriggerRegistryFactory;
import "package:entoli_core/model/sub_sessions.dart" show SubSessionsFactory;
import "package:entoli_core/model/rootfs_store.dart";
import "package:entoli_core/model/config.dart";
import "package:entoli_core/agent/builtin_agent.dart";
import "package:entoli_core/agent/builtin_backend.dart";
import "package:entoli_core/agent/integrations/device_integrations.dart";
import "package:entoli_core/agent/duckduckgo_search.dart";
import "package:entoli_core/agent/tools/agent_tool.dart";
import "package:entoli_core/agent/tools/registry.dart";
import "package:entoli_core/agent/llm/llm_client.dart";
import "package:entoli_core/agent/llm/llm_registry.dart";
import "package:entoli_core/store/prompts/prompt_sources.dart";
import "package:entoli_core/agent/builtin_options.dart";
import "package:entoli_shell/entoli_shell.dart" show Toolset;

import "../../data/builtin/llm/providers/presets.dart";
import "../../data/local/local_engine.dart";
import "../../data/local/local_prefill.dart";
import "host.dart";
export "host.dart"
    show
        processEnv,
        byteRepairBinDir,
        cacheDir,
        hostToolsDirIn,
        captureLoginPath,
        createAgentBrowser,
        createAppleFm,
        createAppUpdateHost,
        createByteRepairStore,
        cliCacheRoot,
        cliGuestOf,
        createAssistantLaunch,
        createCloudBoard,
        createFileWatches,
        createLanSignaling,
        createLocalEngine,
        createReminderAlarms,
        createRootfsStore,
        createSecretStore,
        createVoice,
        createVoiceModelStore,
        dataDir,
        deleteTree,
        deviceAbi,
        deviceHostname,
        hostConfinement,
        installBundledTools,
        linuxHostOf,
        listenForIntents,
        readOnlyDirs,
        setupComplete;

// The app's platform seam: what the app builds per platform is resolved here
// or in `host.dart`, re-exported. An adapter's own factories are called from
// `main` directly.

/// The agent, wired to what this platform can reach and to whatever the
/// settings page last wrote. [libraries] is Entoli's commands and agents per
/// project — the default's is the base set every other project inherits. The
/// agent expands references itself, against the project's library. [store] is
/// the chat store, which the agent needs to write artifacts to the chat's
/// `artifacts/` dir.
BuiltinBackend createBackend(
  AppConfig config,
  Map<String?, PromptLibrary> libraries,
  ChatStore store, {
  Toolset? tools,
  RootfsStore? rootfs,
  String? abi,
  String? byteRepairBinDir,
  String? hostToolsDir,
  required AppSecrets secrets,
  String? loginPath,
  TriggerRegistryFactory? triggerRegistry,
  SubSessionsFactory? subSessions,
  SettingsEditor? editSettings,
  AgentBrowser browser = const UnavailableAgentBrowser(),
  DeviceIntegrations? integrations,
  required List<LlmProvider> Function() endpoints,
  required bool cutsUtterances,
}) {
  AppSettings settings() => AppSettings.load(config);
  final backend = BuiltinBackend(
    config: config,
    shell: platformShell(
      environment: () => settings().environment,
      // Resolved per command rather than once: a Linux installed from the
      // settings page reaches the next command, and one deleted stops being
      // where commands run without the app having to be restarted.
      driver: ({String? project}) => platformDriver(
        defaultSkillsBundledDir: config.bundledSkillsDir(),
        defaultUserSkillsDir: config.promptsDir(CompletionKind.skill),
        projectSkillsBundledDir: project == null
            ? null
            : config.bundledSkillsDir(project: project),
        projectUserSkillsDir: project == null
            ? null
            : config.promptsDir(CompletionKind.skill, project: project),
        tools: tools,
        proot: tools?.proot,
        store: rootfs,
        rootfsId: settings().rootfsId,
        abi: abi,
        project: project,
        config: config,
        byteRepairBinDir: byteRepairBinDir,
        loginPath: loginPath,
      ),
      // iOS resolves its own shell (IshShell, not LocalShell) from these —
      // the driver callback above is exec-based and iOS denies a child
      // process. The id rides in as a thunk there too, so an install or a
      // deletion on the Terminal page reaches the next command.
      dataDir: config.dataDir,
      rootfsStore: rootfs,
      rootfsId: () => settings().rootfsId,
      hostToolsDir: hostToolsDir,
    ),
    webSearch: DuckDuckGoSearch(),
    browser: browser,
    integrations: integrations,
    store: store,
    triggerRegistry: triggerRegistry,
    subSessions: subSessions,
    editSettings: editSettings,
    registry: LlmRegistry(
      endpoints: endpoints,
      cutsUtterances: cutsUtterances,
      // Settings wins, but a key already exported is found without having to
      // be pasted in.
      lookupEnv: (name) => settings().environment[name] ?? processEnv(name),
      // The stored keys are the middle of the order in the registry: pasted
      // config wins over them, they win over a named variable.
      lookupKey: secrets.providerKey,
    ),
    // Read fresh per turn rather than captured: the slider is a setting, and
    // an edit reaches the next turn the way the environment does.
    options: BuiltinOptions(
      stepLimit: settings().turnMaxSteps ?? AppSettings.defaultTurnMaxSteps,
    ),
  );
  for (final entry in libraries.entries) {
    backend.setLibrary(entry.key, entry.value);
  }
  return backend;
}

/// The on-device prompt warm-up, built where the shell that words the system
/// prompt and the engine it warms both are. Null where the build runs no
/// on-device models. It reads the settings fresh on each run for the reason
/// the engine's client does: they are edited between turns.
///
/// The warm-up prompt is `systemPrompt` and nothing else — the body a real turn
/// sends as its first system message, with the per-chat `turnPrompt` that
/// follows it left off. That is what makes the warm-up's shortest key equal to
/// every chat's: the two hash the same message. The tools and the prompt are read off
/// one [ToolOffer] with the defaults a normal chat on this device has, for the
/// same reason.
LocalPrefill? createLocalPrefill(
  BuiltinBackend backend,
  LocalEngine engine,
  BackgroundWork background,
  AppConfig config,
) {
  if (!engine.controls.contains(LocalControl.prefill)) return null;
  final shell = backend.shell;
  return LocalPrefill(
    engine: engine,
    background: background,
    // One settings read per warm, feeding both the serve options and the
    // prompt, so the two cannot be built from different snapshots.
    warmup: () {
      final now = AppSettings.load(config);
      // What a default top-level turn is offered: the device's facts, no
      // project's takes, nothing headless. A turn a built-in project narrows
      // misses the warmed prefix rather than the cache serving a list no turn
      // sends. The tone and citations answers are the app's for the same
      // reason: a project that pins its own in `project.json` sends a body
      // that differs here, and misses the prefix too — the app-level answer
      // is the one every chat shares.
      final offer = ToolOffer(
        caps: AgentCapabilities.forTurn(
          commands: shell.canRunCommands,
          disabled: const {},
        ),
        // The same skills a turn's prompt lists, off the same library the
        // backend holds — a warm-up built without them caches a prefix no
        // chat ever sends.
        skills:
            backend.libraryFor(null)?.entries(CompletionKind.skill) ?? const [],
        // A default turn has auto-memory off, so the warmed prefix carries no
        // memory tools; a turn with them misses the cache rather than the
        // cache serving a list no turn sends. Every top-level chat has a
        // `resources/` to copy out of.
        attachments: true,
        background: shell.canRunInBackground,
      );
      return (
        options: LocalOptions.fromSettings(now),
        messages: [
          agentSystemMessage(
            platform: shell.platformDescription,
            profile: now.profile,
            tone: now.tone,
            citations: now.citations,
            offer: offer,
          ),
          const LlmMessage(role: LlmRole.user, text: "Hello"),
        ],
        tools: toolDefinitions(offer, offeredTools(offer)),
      );
    },
  );
}

/// The version this build was made from, out of the `version.json` asset that
/// `tool/prepare.sh` writes from pubspec. It is the shipping app's asset, not
/// this package's, so its key has no package prefix. Null if it could not be
/// read, which About leaves the line out for.
Future<String?> appVersion() async {
  try {
    final source = await rootBundle.loadString("assets/version.json");
    return (jsonDecode(source) as Map<String, dynamic>)["version"] as String?;
  } catch (_) {
    return null;
  }
}

ChatStore createChatStore(AppConfig config) =>
    FileChatStore(config, deleteTree: deleteTree, readOnlyDirs: readOnlyDirs);

/// The presets and the user's own beside them. [project]'s overrides are
/// layered on the default set; `null` is the default project.
List<PromptSource> createPromptSources(AppConfig config, {String? project}) => [
  BundledPrompts(config: config, project: project),
  DirectoryPrompts(config, project: project),
];
