import "dart:convert";

import "package:flutter/services.dart" show rootBundle;
import "package:entoli_core/store/file_chat_store.dart";
import "package:entoli_core/model/agent_browser.dart";
import "package:entoli_core/model/app_data.dart" show AppData;
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/artifact.dart";
import "package:entoli_core/model/mcp_server_editor.dart";
import "package:entoli_core/model/app_secrets.dart";
import "package:entoli_core/model/background_work.dart";
import "package:entoli_core/model/chat_store.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/media_tools.dart";
import "package:entoli_core/model/prompt_library.dart";
import "package:entoli_core/model/trigger_manager.dart"
    show TriggerRegistryFactory;
import "package:entoli_core/model/delegation.dart" show DelegationFactory;
import "package:entoli_core/model/config.dart";
import "package:entoli_core/agent/builtin_agent.dart";
import "package:entoli_core/agent/builtin_backend.dart";
import "package:entoli_core/agent/integrations/device_integrations.dart";
import "package:entoli_core/agent/mcp/mcp_servers.dart";
import "package:entoli_core/agent/duckduckgo_search.dart";
import "package:entoli_core/agent/tools/agent_tool.dart";
import "package:entoli_core/agent/tools/registry.dart";
import "package:entoli_core/agent/llm/llm_client.dart";
import "package:entoli_core/agent/llm/llm_registry.dart";
import "package:entoli_core/store/prompts/prompt_sources.dart";
import "package:entoli_core/agent/builtin_options.dart";
import "package:entoli_core/model/settings/origin.dart";
import "package:entoli_core/model/settings/settings_repo.dart";
import "package:entoli_core/model/shell.dart";

import "../../data/builtin/llm/providers/presets.dart";
import "../../data/local/local_engine.dart";
import "../../data/local/local_prefill.dart";
import "host.dart";
export "host.dart"
    show
        processEnv,
        cacheDir,
        hostToolsDirIn,
        captureLoginPath,
        createAgentBrowser,
        appleHandshakeFailed,
        createAppleFm,
        createAppUpdateHost,
        createAssistantLaunch,
        createCloudBoard,
        createFileWatches,
        createLanSignaling,
        createLocalEngine,
        createReminderAlarms,
        createRootfsStore,
        createSecretStore,
        createStartupTools,
        createLiveDevices,
        createVoice,
        createVoiceModelStore,
        dataDir,
        deleteTree,
        deviceAbi,
        deviceHostname,
        installBundledTools,
        listenForIntents,
        readOnlyDirs,
        toolsDir;

// The app's platform seam: what the app builds per platform is resolved here
// or in `host.dart`, re-exported. An adapter's own factories are called from
// `main` directly.

/// The agent, wired to what this platform can reach and to whatever the
/// settings page last wrote. [libraries] is Entoli's commands and agents per
/// project, the default's being the base set every other project inherits;
/// [store] is the chat store the agent writes artifacts into, and [shell] is
/// where its commands run.
BuiltinBackend createBackend(
  AppConfig config,
  Map<String?, PromptLibrary> libraries,
  ChatStore store, {
  required SettingsRepo settings,
  required Shell shell,
  required AppSecrets secrets,
  TriggerRegistryFactory? triggerRegistry,
  DelegationFactory? delegation,
  SettingsEditor? editSettings,
  McpServerEditor? editMcp,
  AgentBrowser browser = const UnavailableAgentBrowser(),
  MediaPorts? mediaTools,
  DeviceIntegrations? integrations,
  McpServers? mcp,
  required List<LlmProvider> Function() endpoints,
  required bool cutsUtterances,
}) {
  AppSettings app() => settings.appAt(SettingsOrigin.here);
  final backend = BuiltinBackend(
    config: config,
    settingsRepo: settings,
    shell: shell,
    webSearch: DuckDuckGoSearch(),
    mediaTools: mediaTools,
    browser: browser,
    integrations: integrations,
    mcp: mcp,
    store: store,
    triggerRegistry: triggerRegistry,
    delegation: delegation,
    editSettings: editSettings,
    editMcp: editMcp,
    registry: LlmRegistry(
      endpoints: endpoints,
      cutsUtterances: cutsUtterances,
      // Settings wins, but a key already exported is found without having to
      // be pasted in.
      lookupEnv: (name) => app().environment[name] ?? processEnv(name),
      // The stored keys are the middle of the order in the registry: pasted
      // config wins over them, they win over a named variable.
      lookupKey: secrets.providerKey,
    ),
    // Read fresh per turn rather than captured: the slider is a setting, and
    // an edit reaches the next turn the way the environment does.
    options: BuiltinOptions(
      stepLimit: app().turnMaxSteps ?? AppSettings.defaultTurnMaxSteps,
    ),
  );
  for (final entry in libraries.entries) {
    backend.setLibrary(entry.key, entry.value);
  }
  return backend;
}

/// The on-device prompt warm-up, built where the shell that words the system
/// prompt and the engine it warms both are; null where the build runs no
/// on-device models. It reads the settings fresh on each run for the reason
/// the engine's client does: they are edited between turns. The warm-up prompt
/// is `systemPrompt` and nothing else, so its shortest key equals every chat's:
/// the two hash the same message. The tools and the prompt are read off one
/// [ToolOffer] with the defaults a normal chat on this device has, for the same
/// reason.
LocalPrefill? createLocalPrefill(
  BuiltinBackend backend,
  LocalEngine engine,
  BackgroundWork background,
  SettingsRepo settings,
) {
  if (!engine.controls.contains(LocalControl.prefill)) return null;
  final shell = backend.shell;
  return LocalPrefill(
    engine: engine,
    background: background,
    // One settings read per warm, feeding both the serve options and the
    // prompt, so the two cannot be built from different snapshots.
    warmup: () {
      final now = settings.appAt(SettingsOrigin.here);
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
          browser: backend.browser.configured,
          media: backend.mediaTools != null,
        ),
        // The same skills a turn's prompt lists, off the same library a
        // turn reads — a warm-up built without them caches a prefix no
        // chat ever sends.
        skills:
            backend
                .libraryFor(null, madeUsingEntoli: now.madeUsingEntoli)
                ?.entries(CompletionKind.skill) ??
            const [],
        // A default turn has auto-memory off, so the warmed prefix carries no
        // memory tools; a turn with them misses the cache rather than the
        // cache serving a list no turn sends. Every top-level chat has a
        // `resources/` to copy out of.
        attachments: true,
        editsSettings: backend.editSettings != null,
        editsMcp: backend.editMcp != null,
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
/// `tool/prepare.sh` writes from pubspec; it is the shipping app's asset, not
/// this package's, so its key has no package prefix.
Future<String?> appVersion() async {
  try {
    final source = await rootBundle.loadString("assets/version.json");
    return (jsonDecode(source) as Map<String, dynamic>)["version"] as String?;
  } catch (_) {
    return null;
  }
}

ChatStore createChatStore(
  AppConfig config,
  AppData data, {
  ArtifactRevisions? revisions,
}) => FileChatStore(
  config,
  data,
  deleteTree: deleteTree,
  readOnlyDirs: readOnlyDirs,
  revisions: revisions,
);

/// The presets and the user's own beside them. [project]'s overrides are
/// layered on the default set; `null` is the default project.
List<PromptSource> createPromptSources(
  AppConfig config, {
  String? project,
  required SettingsRepo settings,
}) => [
  BundledPrompts(config: config, project: project, settings: settings),
  DirectoryPrompts(config, project: project, settings: settings),
];
