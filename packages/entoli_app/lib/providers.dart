import "dart:async";

import "package:entoli_core/model/l10n/translation.dart" show Phrase;
import "package:entoli_core/agent/mcp/mcp_prompts.dart";
import "package:clock/clock.dart";
import "package:flutter/foundation.dart";
import "package:flutter/services.dart" show rootBundle;
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_riverpod/misc.dart"
    show ProviderFamily, ProviderListenable;
import "package:http/http.dart" as http;
import "package:uuid/uuid.dart";
import "package:entoli_core/model/app_data.dart";
import "package:entoli_core/model/config.dart";
import "package:entoli_core/model/settings/address.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/settings/origin.dart";
import "package:entoli_core/model/settings/setting.dart";
import "package:entoli_core/model/settings/settings_repo.dart";
import "package:entoli_core/model/chat_intents.dart";
import "package:entoli_core/model/file_tools.dart" show resolveWorkspacePath;
import "package:entoli_core/model/agent_face.dart";
import "package:entoli_core/model/bot_avatar/definition.dart";
import "package:entoli_core/model/bot_avatar/spec.dart";
import "package:entoli_core/model/agent_backend.dart";
import "package:entoli_core/model/app_restart.dart";
import "package:entoli_core/model/sign_in_page.dart";
import "package:entoli_core/model/link_launcher.dart";
import "package:entoli_core/model/share_sheet.dart";
import "package:entoli_core/view/code_scanner.dart";
import "package:entoli_core/model/app_secrets.dart";
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/confinement.dart";
import "package:entoli_core/agent/integrations/device_integrations.dart";
import "package:entoli_core/agent/mcp/auth/mcp_sign_in.dart";
import "package:entoli_core/agent/mcp/mcp_connection.dart";
import "package:entoli_core/agent/mcp/mcp_servers.dart";
import "package:entoli_core/agent/mcp/protocol/mcp_session.dart"
    show McpClientInfo;
import "package:entoli_core/model/agent_browser.dart";
import "package:entoli_core/model/app_update.dart";
import "package:entoli_core/model/app_theme.dart";
import "package:entoli_core/model/assistant_launch.dart";
import "package:entoli_core/model/file_picker.dart";
import "package:entoli_core/model/clipboard_files.dart";
import "package:entoli_core/model/backup_handoff.dart";
import "package:entoli_core/model/background_work.dart";
import "package:entoli_core/model/builtin_project.dart";
import "package:entoli_core/model/chat_repository.dart";
import "package:entoli_core/model/chat_store.dart";
import "package:entoli_core/model/llm_provider.dart";
import "package:entoli_core/model/model_capability.dart";
import "package:entoli_core/model/model_registry.dart";
import "package:entoli_core/model/local_llm.dart";
import "package:entoli_core/model/local_model.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/offline_project.dart"
    show OfflineProject, isOfflineProject;
import "package:entoli_core/model/profile.dart";
import "package:entoli_core/model/project_settings.dart";
import "package:entoli_core/model/provider_usage.dart";
import "package:entoli_core/model/project.dart"
    show
        ProjectRef,
        defaultProjectDir,
        emptyChatQuestionFor,
        everyProject,
        omadaFor;
import "package:entoli_core/model/prompt_library.dart";
import "package:entoli_core/model/reminder_alarms.dart";
import "package:entoli_core/model/trigger.dart";
import "package:entoli_core/model/trigger_kinds.dart";
import "package:entoli_core/model/trigger_runner.dart";
import "package:entoli_core/transcript/translation.dart"
    show translationProvider;
import "package:entoli_core/model/turn_sender.dart";
import "package:entoli_core/model/trigger_manager.dart";
import "package:entoli_core/model/rootfs.dart" show LinuxHost, NoLinux;
import "package:entoli_core/model/rootfs_store.dart";
import "package:entoli_core/model/shell.dart";
import "package:entoli_core/model/temp_chat_ttl.dart";
import "package:entoli_core/model/tone.dart";
import "package:entoli_core/model/tristate.dart";
import "package:entoli_core/model/turn_keep_alive.dart";
import "package:entoli_core/model/live_voice.dart";
import "package:entoli_core/model/voice.dart";
import "package:entoli_core/model/voice_model.dart"
    show
        TinyAsrModel,
        TinyAsrPack,
        VoiceEngine,
        VoiceLanguage,
        VoiceModel,
        sherpaEngines,
        tinyAsrModelId,
        tinyAsrPacksInOrder;
import "package:entoli_core/model/voice_model_store.dart";
import "package:entoli_core/model/workspace.dart" show Workspace;
export "package:entoli_core/transcript/handoff.dart";
import "package:entoli_core/model/room/turn.dart"
    show Backoff, exponentialBackoff;
import "package:entoli_core/agent/llm/providers/provider.dart" show LlmProvider;
import "package:entoli_core/agent/builtin_backend.dart";
import "package:entoli_core/store/linked_instructions_store.dart";
import "package:entoli_core/store/prompts/prompt_sources.dart" show promptTiers;

import "app/app_menus.dart";
import "app/model_role.dart";
import "app/settings/model_roles.dart";
import "app/voice/voice_slots.dart";
import "../core/platform/platform.dart"
    show createFileWatches, createPromptSources, processEnv;
import "core/platform/mcp_redirect_server.dart";
import "data/builtin/llm/on_device_provider.dart" show OnDeviceProvider;
import "data/builtin/llm/providers/presets.dart"
    show
        AccountProvider,
        CliProvider,
        cliProviderPresets,
        providerOf,
        withPresetDefaults;
import "data/local/apple_fm.dart" show AppleFm;
import "data/local/local_engine.dart";
import "data/local/file_trigger_store.dart";
import "data/bot_avatar_library.dart";
import "data/model_catalog.dart" show ModelCatalogRefresher;
import "data/tls.dart" show tlsClient;
import "data/prompts/agent_pictures.dart";
import "data/local/local_prefill.dart";
import "data/local/startup_tools.dart";
import "data/sync/sync_hub.dart";
import "data/sync/auto_connect.dart";
import "data/sync/cloud/cloud_sync.dart";
import "data/sync/sync_keep_alive.dart";

final chatStoreProvider = Provider<ChatStore>(
  (ref) => throw UnimplementedError(),
);
final agentBackendProvider = Provider<AgentBackend>(
  (ref) => throw UnimplementedError(),
);
final shellProvider = Provider<Shell>((ref) => throw UnimplementedError());

/// Where the shell for [workspace] is standing, live; [workspaceHome] is only
/// what the shell needs to word the guest's fallback.
final chatShellCwdProvider =
    Provider.family<
      ValueListenable<String?>?,
      ({String? workspace, String? workspaceHome})
    >((ref, key) {
      final workspace = key.workspace;
      if (workspace == null) return null;
      return ref
          .watch(shellProvider)
          .sessionCwd(workspace, home: key.workspaceHome);
    });
final appConfigProvider = Provider<AppConfig>(
  (ref) => throw UnimplementedError(),
);

/// One per config, so the store's queue keeps two pages' saves from
/// overwriting each other.
final linkedInstructionsStoreProvider = Provider(
  (ref) => LinkedInstructionsStore(ref.watch(appConfigProvider)),
);

/// The client the marketplace's fetches ride; overridden in tests, whose
/// binding answers 400.
final marketplaceClientProvider = Provider<http.Client>(
  (ref) => throw UnimplementedError(),
);
final filePickerProvider = Provider<FilePicker>(
  (ref) => throw UnimplementedError(),
);
final clipboardFilesProvider = Provider<ClipboardFiles>(
  (ref) => throw UnimplementedError(),
);
final backupHandoffProvider = Provider<BackupHandoff>(
  (ref) => throw UnimplementedError(),
);
final appRestartProvider = Provider<AppRestart>(
  (ref) => throw UnimplementedError(),
);
final voiceProvider = Provider<Voice>((ref) => throw UnimplementedError());

/// [Voice.engines], asked once at startup: a file check, TinyASR's library
/// loading only when a pack listens.
final voiceEnginesProvider = Provider<Set<VoiceEngine>>((ref) => sherpaEngines);

/// Whether this build can run a voice model: a system sentinel is the
/// probe's to answer, a downloaded one needs its engine.
final voiceModelRunsProvider = Provider<bool Function(VoiceModel)>((ref) {
  final engines = ref.watch(voiceEnginesProvider);
  return (m) => m.isNative || engines.contains(m.engine);
});

final liveDevicesProvider = Provider<LiveDevices>(
  (ref) => throw UnimplementedError(),
);
final assistantLaunchProvider = Provider<AssistantLaunch>(
  (ref) => throw UnimplementedError(),
);

/// Every `entoli://` link, launched or after; bound in `main` to
/// `entoli_links`.
final appLinksProvider = Provider<Stream<Uri>>(
  (ref) => throw UnimplementedError(),
);

/// Where a URL leaves the app, for pages that do not go through
/// `LinkOpener`.
final linkLauncherProvider = Provider<LinkLauncher>(
  (ref) => throw UnimplementedError(),
);

/// Where a share link goes to be sent on; bound in `main` to `entoli_share`.
final shareSheetProvider = Provider<ShareSheet>(
  (ref) => throw UnimplementedError(),
);

/// The camera a pairing code is scanned with; bound in `main` to
/// `entoli_scanner`.
final codeScannerProvider = Provider<CodeScanner>(
  (ref) => throw UnimplementedError(),
);
final voiceModelStoreProvider = Provider<VoiceModelStore>(
  (ref) => throw UnimplementedError(),
);

/// Which models a pick can name: what is on disk plus the system-engine
/// sentinels, seeded before the app is built as a lazy scan would read "none".
class InstalledVoiceModels extends InstalledIds {
  InstalledVoiceModels(super.seed, {this.system = const {}});

  /// The sentinels this device can honour, kept apart because a re-scan reads
  /// the store and would drop them; empty with no engines.
  final Set<String> system;

  @override
  Future<Set<String>> scan() async => {
    ...await ref.read(voiceModelStoreProvider).installed(),
    ...system,
  };
}

/// Which of a catalog's ids are installed and whole, seeded before the app is
/// built and refreshed on install; a lazy scan draws every row "not
/// installed" first.
abstract class InstalledIds extends Notifier<Set<String>> {
  InstalledIds(this._seed);

  final Set<String> _seed;

  @override
  Set<String> build() => _seed;

  Future<Set<String>> scan();

  /// A scan that found what was already there tells nobody: the model list
  /// watches this, and rebuilding it asks every provider again.
  Future<void> refresh() async {
    final installed = await scan();
    if (!ref.mounted) return;
    if (installed.length != state.length || !state.containsAll(installed)) {
      state = installed;
    }
  }
}

final installedVoiceModelsProvider =
    NotifierProvider<InstalledVoiceModels, Set<String>>(
      () => InstalledVoiceModels(const {}),
    );

final rootfsStoreProvider = Provider<RootfsStore>(
  (ref) => throw UnimplementedError(),
);

/// The platform's cache directory, bound at the root. Read by what needs it
/// beside the data directory: the import sources keep their database copies
/// there and refuse to read it.
final cacheDirProvider = Provider<String>((ref) => throw UnimplementedError());

class InstalledRootfs extends InstalledIds {
  InstalledRootfs(super.seed);

  @override
  Future<Set<String>> scan() => ref.read(rootfsStoreProvider).installed();
}

final installedRootfsProvider = NotifierProvider<InstalledRootfs, Set<String>>(
  () => InstalledRootfs(const {}),
);

/// gh and Python for the commands, overridden in `main`.
final startupToolsProvider = Provider<StartupTools>(
  (ref) => throw UnimplementedError(),
);

/// Installs [startupToolsProvider]'s at launch and when the Linux changes;
/// kept alive for the session.
final startupToolsInstallProvider = Provider<void>((ref) {
  ref
    ..watch(appSettingsProvider.select((s) => s.rootfsId))
    ..watch(installedRootfsProvider);
  unawaited(ref.watch(startupToolsProvider).install());
});

/// Apple's on-device model, null where this device has none.
final appleFmProvider = Provider<AppleFm?>((ref) => null);

/// What failed to answer as this launch started, each said once the app is up.
final launchFailuresProvider = Provider<List<Phrase>>((ref) => const []);

/// This device's models, built once; it reads the settings and installed set
/// when asked, so its client never goes stale.
final onDeviceModelsProvider = Provider<OnDeviceProvider>((ref) {
  // Rebuilt with what is installed, so `voices()` answers from one scan.
  final installed = ref.watch(installedVoiceModelsProvider);
  final runs = ref.watch(voiceModelRunsProvider);
  final store = ref.watch(voiceModelStoreProvider);
  final voices = [
    for (final id in installed)
      if (store.modelOf(id) case final m? when runs(m)) m,
  ];
  // A pack this build cannot run is installed only to be deleted: no default
  // or picker may name it. TinyASR is one model built over whichever of its
  // packs are installed; the packs themselves are never served, nor is the
  // model's own tinylid record, which only says the shared file is there.
  final packs = tinyAsrPacksInOrder(voices.whereType<TinyAsrPack>());
  final served = [
    for (final m in voices)
      if (m is! TinyAsrPack && m is! TinyAsrModel) m,
    if (packs.isNotEmpty)
      TinyAsrModel(packs, hasLid: installed.contains(tinyAsrModelId)),
  ];
  return OnDeviceProvider(
    ref.watch(localEngineProvider),
    () => ref.read(appSettingsProvider),
    texts: () => ref.read(installedLocalModelsProvider),
    voices: () => served,
  );
});

/// What runs downloaded models here, or nothing where no build reached it;
/// overridden in `main`, as readers are synchronous.
final localEngineProvider = Provider<LocalEngine>(
  (ref) => const NoLocalEngine(),
);

class InstalledLocalModels extends InstalledIds {
  InstalledLocalModels(super.seed);

  @override
  Future<Set<String>> scan() => ref.read(localEngineProvider).store.installed();
}

final installedLocalModelsProvider =
    NotifierProvider<InstalledLocalModels, Set<String>>(
      () => InstalledLocalModels(const {}),
    );

/// What is loaded on the device and how far each has got, over the port's own
/// [ValueListenable] rather than a copy, since a turn starts it.
class LocalLlmStatus extends Notifier<List<LocalLlmState>>
    with ListenableValue {
  @override
  List<LocalLlmState> build() => bridge(ref.watch(localEngineProvider).running);
}

final localLlmStateProvider =
    NotifierProvider<LocalLlmStatus, List<LocalLlmState>>(LocalLlmStatus.new);

/// The on-device prompt warm-up, null where there is no server to warm
/// against: everywhere but Android, and some Android builds.
final localPrefillProvider = Provider<LocalPrefill?>((ref) => null);

/// What the warm-up is doing, over the port's own [ValueListenable] like
/// [localLlmStateProvider].
class LocalPrefillStatus extends Notifier<LocalPrefillState?>
    with ListenableValue {
  @override
  LocalPrefillState? build() {
    final prefill = ref.watch(localPrefillProvider);
    return prefill == null ? null : bridge(prefill.state);
  }
}

final localPrefillStateProvider =
    NotifierProvider<LocalPrefillStatus, LocalPrefillState?>(
      LocalPrefillStatus.new,
    );

/// Warms the default downloaded model while prefill is on; read once at
/// startup, it keeps its listeners when unwatched.
final localPrefillTriggerProvider = Provider<void>((ref) {
  final prefill = ref.watch(localPrefillProvider);
  if (prefill == null) return;
  void sync() {
    final target = _prefillTarget(
      ref.read(resolvedSettingsProvider),
      ref.read(installedLocalModelsProvider),
    );
    if (target != null) {
      prefill.warm(target);
    } else {
      prefill.cancel();
    }
  }

  ref.listen(resolvedSettingsProvider, (_, _) => sync());
  ref.listen(installedLocalModelsProvider, (_, _) => sync());
  sync();
});

String? _prefillTarget(AppSettings settings, Set<String> installed) {
  if (!settings.localModelPrefill) return null;
  if (settings.defaultProviderId != localProviderId) return null;
  final id = settings.defaultModelId;
  if (id == null || !installed.contains(id)) return null;
  return id;
}

/// How this device runs a Linux, and so what the Terminal page offers; read
/// once at startup, as it cannot change.
final linuxHostProvider = Provider<LinuxHost>((ref) => const NoLinux());

/// What About says this build is, read once at startup, null where the bundle
/// would not answer.
final appVersionProvider = Provider<String?>((ref) => null);

/// What keeps commands in while no Linux is picked: the session's terminal
/// environment's answer.
final terminalConfinementProvider = Provider<Confinement>(
  (ref) => Confinement.none,
);

/// What this build can do about a newer release: the desktops answer with the
/// real platform half.
final appUpdateHostProvider = Provider<AppUpdateHost>(
  (ref) => const UnavailableAppUpdateHost(),
);

/// The menu bar, where the platform has one.
final appMenusProvider = Provider<AppMenus>((ref) => const NoAppMenus());

/// Overridden in `main` on the phones, where the page opens inside the app.
final signInPagesProvider = Provider<SignInPages>(
  (ref) => const NoSignInPages(),
);

/// The browser the agent drives, the same instance the backend holds.
final agentBrowserProvider = Provider<AgentBrowser>(
  (ref) => const UnavailableAgentBrowser(),
);

/// The device's integrations and their switches, the same instance the
/// backend reads; empty on a device with none.
final deviceIntegrationsProvider = Provider<DeviceIntegrations>(
  (ref) => DeviceIntegrations(ref.watch(appConfigProvider), const []),
);

/// The MCP servers the user added and a connection to each, the same instance
/// the backend gives its turns.
final mcpServersProvider = Provider<McpServers>(
  (ref) => McpServers(
    config: ref.watch(appConfigProvider),
    settings: ref.watch(settingsRepoProvider),
    transports: const NoMcpTransports(),
    client: const McpClientInfo(name: "Entoli", version: "0"),
    launcher: ref.watch(linkLauncherProvider),
  ),
);

/// Signs the user in to an MCP server, over the loopback redirect.
final mcpSignInProvider = Provider<McpSignIn>(
  (ref) => McpSignIn(
    httpClient: http.Client(),
    launcher: ref.watch(linkLauncherProvider),
    catcher: const LoopbackMcpRedirectCatcher(),
  ),
);

/// The chats the sidebar shows as busy: a turn running, or its browser tab
/// open.
final busyChatsProvider = Provider<ValueListenable<Set<String>>>((ref) {
  final turns = ref.watch(agentBackendProvider).runningTurns;
  final tabs = ref.watch(agentBrowserProvider).openTabs;
  final busy = ValueNotifier<Set<String>>({...turns.value, ...tabs.value});
  void update() => busy.value = {...turns.value, ...tabs.value};
  turns.addListener(update);
  tabs.addListener(update);
  ref.onDispose(() {
    turns.removeListener(update);
    tabs.removeListener(update);
    busy.dispose();
  });
  return busy;
});

ModelRef? refOf(ModelChoice choice) => switch (choice) {
  (providerId: final String providerId, modelId: final String modelId) => (
    providerId: providerId,
    modelId: modelId,
  ),
  _ => null,
};

/// Every provider the app can reach, the one list the backend and pickers
/// resolve against; the on-device providers come first, so a `settings.json`
/// using their ids is shadowed.
final modelProvidersProvider = Provider<List<LlmProvider>>((ref) {
  ref.watch(installedVoiceModelsProvider);
  ref.watch(installedLocalModelsProvider);
  return [
    ref.watch(onDeviceModelsProvider),
    ?ref.watch(appleFmProvider)?.endpoint,
    for (final config in ref.watch(
      appSettingsProvider.select((s) => s.llmProviders),
    ))
      providerOf(config),
  ];
});

/// The languages the device's own engines offer; a future because asking
/// Android starts a synthesiser.
final systemVoiceLanguagesProvider = FutureProvider<List<VoiceLanguage>>(
  (ref) => ref.watch(voiceProvider).systemLanguages(),
);

/// The prompt library per project, where `null` is the default and an unseeded
/// project falls back to it; built once, as "Skills and agents" in
/// `packages/entoli_core/lib/model/AGENTS.md` explains.
class PromptLibraryNotifier extends Notifier<PromptLibrary> {
  PromptLibraryNotifier(this.project, [this._initial]);

  final String? project;
  final PromptLibrary? _initial;

  @override
  PromptLibrary build() {
    final seeded = _initial;
    if (seeded != null) return seeded;
    if (project == null) return PromptLibrary.empty;
    return ref.read(promptLibraryProvider(null));
  }

  /// Re-reads the sources and hands the backend its copy; the agent holds one
  /// for the `task` tool and its skills.
  Future<void> reload() async {
    final next = await PromptLibrary.from(
      createPromptSources(
        ref.read(appConfigProvider),
        project: project,
        settings: ref.read(settingsRepoProvider),
      ),
    );
    state = next;
    final backend = ref.read(agentBackendProvider);
    if (backend is BuiltinBackend) backend.setLibrary(project, next);
  }
}

final promptLibraryProvider =
    NotifierProvider.family<PromptLibraryNotifier, PromptLibrary, String?>(
      (project) => PromptLibraryNotifier(project),
    );

/// Reloads every project's library, since a change to the default's directory
/// reaches them all; the per-project reloads overlap.
Future<void> reloadAllPromptLibraries(
  T Function<T>(ProviderListenable<T> provider) read,
) async {
  final named = await read(projectListProvider.future);
  await Future.wait(
    everyProject(
      named,
    ).map((project) => read(promptLibraryProvider(project).notifier).reload()),
  );
}

/// A notifier over one of this device's settings documents: its state is what
/// that document says, and a write of its own is not read back under it.
abstract class _DocumentNotifier<T> extends Notifier<T> {
  @protected
  SettingAddress get address;

  @protected
  T current(SettingsRepo repo);

  @protected
  Future<void> save(T next);

  @override
  T build() {
    final repo = ref.watch(settingsRepoProvider);
    // A scope's write and a peer's merge land in the one document this reads.
    // Told rather than invalidated: invalidating would dispose this notifier
    // and its listeners on its own write.
    final at = address;
    ref.onDispose(ref.watch(appDataProvider).watch(at, onChange: _reloaded));
    return current(repo);
  }

  /// A commit of this notifier's on its way to the document: the document is
  /// not read back under it, which would put the state before the write.
  var _committing = 0;
  var _missedReload = false;

  void _reloaded() {
    if (!ref.mounted) return;
    if (_committing > 0) {
      _missedReload = true;
      return;
    }
    state = current(ref.read(settingsRepoProvider));
  }

  /// Publishes [next] and writes it, putting back what the document holds
  /// where the write failed.
  @protected
  Future<void> commit(T next) async {
    state = next;
    _committing++;
    try {
      await save(next);
    } catch (_) {
      // The document put back what it held: so does this.
      if (ref.mounted) state = current(ref.read(settingsRepoProvider));
      rethrow;
    } finally {
      _committing--;
      if (_committing == 0 && _missedReload) {
        _missedReload = false;
        _reloaded();
      }
    }
  }
}

/// [loaded] with each provider's preset default models over the ones its entry
/// stored, unsaved: the next save writes them. Every origin's settings are
/// read as this, this device's and a paired device's alike.
AppSettings _presetsOver(AppSettings loaded) {
  if (loaded.llmProviders.isEmpty) return loaded;
  return loaded
    ..llmProviders = [
      for (final p in loaded.llmProviders) withPresetDefaults(p),
    ];
}

/// Calls [changed] whenever the model catalog changes, until [ref] is disposed.
void _onCatalogChanged(Ref ref, void Function() changed) {
  ModelCatalog.notifier.addListener(changed);
  ref.onDispose(() => ModelCatalog.notifier.removeListener(changed));
}

class AppSettingsNotifier extends _DocumentNotifier<AppSettings> {
  @override
  SettingAddress get address => SettingAddress.app(SettingsOrigin.here);

  @override
  AppSettings build() {
    _onCatalogChanged(ref, () => unawaited(_keepModelsListed()));
    return super.build();
  }

  @override
  AppSettings current(SettingsRepo repo) => _presetsOver(repo.app.copy());

  @override
  Future<void> save(AppSettings next) =>
      ref.read(settingsRepoProvider).writeAll(next.doc, address);

  Future<void> toggleFavourite(ModelRef model) => _update((s) {
    s.favouriteModels = s.favouriteModels.contains(model)
        ? [...s.favouriteModels.where((f) => f != model)]
        : [...s.favouriteModels, model];
  });

  Future<void> setReasoningEffort(ReasoningEffort value) =>
      _update((s) => s.reasoningEffort = value);

  /// Adds a hand-described model, replacing one with the same id and
  /// [replacing] in the same write.
  Future<void> putCustomModel(
    String providerId,
    ModelInfo model, {
    (String, String)? replacing,
  }) => _editCustomModels(
    (provider, models) => [
      for (final m in models)
        if ((provider, m.id) != (providerId, model.id) &&
            (provider, m.id) != replacing)
          m,
      if (provider == providerId) model,
    ],
  );

  Future<void> removeCustomModel(String providerId, String modelId) =>
      _editCustomModels(
        (provider, models) => [
          for (final m in models)
            if ((provider, m.id) != (providerId, modelId)) m,
        ],
      );

  /// The model list is built from these, so it is rebuilt with them.
  Future<void> _editCustomModels(
    List<ModelInfo> Function(String providerId, List<ModelInfo> models) edit,
  ) async {
    await _update(
      (s) => s.llmProviders = [
        for (final p in s.llmProviders)
          p.copyWith(customModels: edit(p.id, p.customModels)),
      ],
    );
    ref.invalidate(availableModelsProvider);
  }

  /// Read when a command runs, so an edit reaches the next one.
  Future<void> setEnvironment(Map<String, String> env) =>
      _update((s) => s.environment = Map.unmodifiable(env));

  Future<void> setTurnRetries(int value) =>
      _update((s) => s.turnRetries = value);

  Future<void> setOmadaMaxGenerations(int value) =>
      _update((s) => s.omadaMaxGenerations = value);

  /// The Omada ordering default for projects that picked none of their own.
  Future<void> setOmadaOrdering(OmadaOrdering? value) =>
      _update((s) => s.omadaOrdering = value);

  /// The step limit a direct turn runs under; null is the backend's default,
  /// and `0` removes the limit.
  Future<void> setTurnMaxSteps(int? value) =>
      _update((s) => s.turnMaxSteps = value);

  /// Whether auto-compact runs at [setAutoCompactPercent]'s share of the
  /// window; manual `/compact` needs nothing here.
  Future<void> setAutoCompact(bool value) =>
      _update((s) => s.autoCompact = value);

  Future<void> setAutoCompactPercent(int value) =>
      _update((s) => s.autoCompactPercent = value);

  Future<void> setBackupProviderKeys(bool value) =>
      _update((s) => s.backupProviderKeys = value);

  Future<void> setAutoMemory(bool value) =>
      _update((s) => s.autoMemory = value);

  /// Saves the profile page in one write; `null` clears [profile] and keeps
  /// every other setting.
  Future<void> saveProfileSettings({
    Profile? profile,
    Tone? tone,
    bool? citations,
    bool? madeUsingEntoli,
  }) => _update(
    (s) => s
      ..profile = profile
      ..tone = tone ?? s.tone
      ..citations = citations ?? s.citations
      ..madeUsingEntoli = madeUsingEntoli ?? s.madeUsingEntoli,
  );

  Future<void> setAppTheme(AppTheme theme) =>
      _update((s) => s.appTheme = theme);

  /// Whether the new-chat screen names commands and agents as chips.
  Future<void> setShowCommandChips(bool value) =>
      _update((s) => s.showCommandChips = value);

  /// Which browser the agent drives; null turns its tools off.
  Future<void> setAgentBrowser(String? value) =>
      _update((s) => s.agentBrowser = value);

  /// Which project the assistant gesture opens a chat in. Null is the default
  /// project.
  Future<void> setAssistantProject(String? project) =>
      _update((s) => s.assistantProject = project);

  /// What voice mode uses [slot] for; picking a voice resets the speaker, as
  /// not every model has speaker 40.
  Future<void> setVoiceModel(ModelSlot slot, ModelChoice choice) =>
      _update((s) {
        slot.assign(s, choice);
        if (slot == voiceSpeechSlot) s.voiceSpeaker = 0;
      });

  /// The language the system engines are asked for, or null for the device's;
  /// it reaches the next session, not the one running.
  Future<void> setVoiceLanguage(String? tag) =>
      _update((s) => s.voiceLanguage = tag);

  /// Which Linux the agent's commands run inside, null for Android itself; it
  /// reaches the next command, as the shell resolves it per command.
  Future<void> setRootfs(String? id) => _update((s) => s.rootfsId = id);

  /// How many local models may load at once; lowering it does not stop
  /// anything until the next turn.
  Future<void> setMaxLocalModels(int? count) => _applyLocal(
    (s) => s.doc.set(
      SettingKeys.maxLocalModels,
      count?.clamp(1, maxLocalModelsAllowed),
    ),
  );

  /// Which accelerator it is offloaded to, by the name `--list-devices` gave
  /// it. Null is auto.
  Future<void> setLocalDevice(String? device) =>
      _applyLocal((s) => s.localModelDevice = device);

  Future<void> setLocalContext(int? tokens) =>
      _applyLocal((s) => s.localModelContext = tokens);

  Future<void> setLocalPrefill(bool? on) =>
      _applyLocal((s) => s.doc.set(SettingKeys.localModelPrefill, on));

  /// How many cores the server runs on, null for every big core; reaches the
  /// next server, not the running one.
  Future<void> setLocalThreads(int? threads) =>
      _applyLocal((s) => s.localModelThreads = threads);

  /// How many prompt prefixes to keep warmed on disk, null for the default
  /// (ten) and `0` for off.
  Future<void> setLocalKvCachePrompts(int? prompts) =>
      _applyLocal((s) => s.localModelKvCachePrompts = prompts);

  /// Stores one field and rebuilds the model list, writing only that field so
  /// no other value is written back; running is reconciled when a turn asks.
  Future<void> _applyLocal(void Function(AppSettings) change) async {
    await _update(change);
    ref.invalidate(availableModelsProvider);
  }

  /// Sets the app-level temporary-chat TTL, re-anchoring every chat so badges
  /// and the sidebar filter stay current.
  Future<void> setTempChatTtl(TempChatTtl? ttl) async {
    await _update((s) => s.doc.set(SettingKeys.tempChatTtl, ttl));
    await ref.read(chatRepositoryProvider).reanchorAllTtl();
  }

  /// Adds or updates an endpoint, writing [setKey] first for the rebuild that
  /// reads it; [adopt] answers new chats at its own default.
  Future<void> upsertProvider(
    LlmProviderConfig provider, {
    String? setKey,
    bool adopt = false,
  }) async {
    if (provider.id.isEmpty) {
      provider = provider.copyWith(id: const Uuid().v4());
    }
    // The key first: the settings state change below is what rebuilds the
    // section drawing the row, and the row reads the store — so the key has
    // to be in it before that rebuild runs.
    final keyMoved =
        setKey != null &&
        await ref.read(appSecretsProvider).setProviderKey(provider.id, setKey);
    final existing = state.llmProviders;
    final isNew = existing.every((p) => p.id != provider.id);
    // A key is kept outside the document: where the document did not move,
    // the store's watch offers nothing and the sync is told here instead.
    var written = false;
    final unwatch = ref
        .read(appDataProvider)
        .watch(address, onChange: () => written = true);
    try {
      await _update((s) {
        // An edited one keeps its place, which Automatic goes by.
        s.llmProviders = List.unmodifiable([
          for (final p in existing) p.id == provider.id ? provider : p,
          if (isNew) provider,
        ]);
        if (adopt) {
          assignRole(s, defaultRole, (providerId: provider.id, modelId: null));
        }
      });
    } finally {
      unwatch();
      // A refused write leaves the key stored all the same.
      if (ref.mounted) {
        if (keyMoved && !written) ref.read(settingsSyncProvider)?.changed();
        ref.invalidate(availableModelsProvider);
      }
    }
  }

  /// Writes the endpoints as given, deleting a removed provider's stored key
  /// and account; [replacedBy] names what stands in for a removed id.
  Future<void> setProviders(
    List<LlmProviderConfig> providers, {
    Map<String, String> replacedBy = const {},
  }) async {
    final kept = providers.map((p) => p.id).toSet();
    final removed = [
      for (final p in state.llmProviders)
        if (!kept.contains(p.id)) p,
    ];
    // Deleted before the state change, for the same reason the upsert stores
    // first: the rebuild the state change starts reads the store.
    final secrets = ref.read(appSecretsProvider);
    final programs = ref.read(cliProgramsProvider);
    for (final provider in removed) {
      await secrets.setProviderKey(provider.id, null);
      await accountOf(programs, provider)?.forget();
    }
    final gone = {for (final p in removed) p.id};
    await _update((s) {
      s.llmProviders = List.unmodifiable(providers);
      if (replacedBy.isNotEmpty) {
        s.providerAliases = {...s.providerAliases, ...replacedBy};
      }
      for (final role in modelRoles.slots) {
        final choice = role.of(s);
        if (replacedBy[choice.providerId] case final standIn?) {
          role.assign(s, (providerId: standIn, modelId: choice.modelId));
        }
      }
      modelRoles.drop(s, (_, held) => gone.contains(held.providerId));
    });
    ref.invalidate(availableModelsProvider);
  }

  /// Puts a setting naming [model] back to Automatic, as it is deleted.
  Future<void> forgetModel(ModelRef model) =>
      _update((s) => modelRoles.drop(s, (_, held) => held == model));

  /// Puts a setting naming a model its provider no longer lists back to
  /// Automatic, as the catalog changes.
  Future<void> _keepModelsListed() async {
    final listed = _listed(state);
    bool drop(AppSettings s) => modelRoles.drop(
      s,
      (slot, held) =>
          slot.listed &&
          held.modelId != null &&
          listed[held.providerId]?.contains(held.modelId) == false,
    );
    if (listed.isNotEmpty && drop(state.copy())) await _update(drop);
  }

  /// What each provider offers, for those listing from models.dev; none
  /// before the catalog is fetched.
  static Map<String, Set<String>> _listed(AppSettings s) {
    final catalog = ModelCatalog.current;
    if (catalog.fetched == null) return const {};
    return {
      for (final config in s.llmProviders)
        if (providerOf(config) case final provider
            when provider.modelsUrl == null && catalog.entryOf(config) != null)
          config.id: {for (final m in provider.models(catalog)) m.id},
    };
  }

  /// What the tour's Done writes.
  Future<void> finishTour() => _update(
    (s) => s
      ..licenceAccepted = true
      ..providerSet = true,
  );

  /// Cleared by unticking the licence.
  Future<void> setLicenceAccepted(bool accepted) =>
      _update((s) => s.licenceAccepted = accepted);

  /// What the model page's Done writes.
  Future<void> setProviderSet() => _update((s) => s.providerSet = true);

  Future<void> put<T extends Object>(Setting<T> setting, T? value) =>
      _update((s) => s.doc.set(setting, value));

  Future<void> putAll(Map<Setting, Object?> values) =>
      _update((s) => s.doc.setAll(values));

  /// Changes a copy and publishes it; editing in place would save and update
  /// nothing on screen.
  Future<void> edit(void Function(AppSettings) change) => _update(change);

  Future<void> _update(void Function(AppSettings) change) {
    final next = state.copy();
    change(next);
    return commit(next);
  }
}

/// The roles a device's own small model answers where it has one.
const List<ModelRoleKeys> _shortAskRoles = [
  titleRole,
  suggestRole,
  classifierRole,
];

/// Every setting that names a model, with what a provider suggests for it.
final modelRoles = ModelRoles([
  const ModelSlot(
    defaultRole,
    ModelRole.agent,
    suggested: LlmProvider.chatModelOf,
  ),
  for (final keys in _shortAskRoles)
    ModelSlot(keys, ModelRole.shortAsk, suggested: LlmProvider.lightModelOf),
  const ModelSlot(
    memoryRole,
    ModelRole.text,
    suggested: LlmProvider.lightModelOf,
  ),
  ModelSlot(
    imageRole,
    ModelRole.image,
    suggested: (provider) => provider.imageModel,
  ),
  voiceRecognitionSlot,
  voiceSpeechSlot,
  voiceLiveSlot,
  voiceTalkerSlot,
]);

/// What can run models here, which every model setting asks.
final deviceModelsProvider = Provider<DeviceModels>((ref) {
  // Which hosted model can do what is the catalog's word, which lands late.
  _onCatalogChanged(ref, ref.invalidateSelf);
  return DeviceModels(
    serving: ref.watch(modelProvidersProvider),
    cutsUtterances: ref.watch(voiceProvider).hasModelCatalog,
  );
});

/// The settings with every model resolved to what answers it now;
/// [appSettingsProvider] holds what the user picked.
final resolvedSettingsProvider = Provider<AppSettings>(
  (ref) => modelRoles.resolve(
    ref.watch(appSettingsProvider),
    ref.watch(deviceModelsProvider),
  ),
);

/// The device whose settings the page being built draws: this one's, unless
/// a paired device's settings page overrides it.
final pairedSettingsOriginProvider = Provider<SettingsOrigin>(
  (ref) => SettingsOrigin.here,
);

typedef _ModelRoleAt = ({ModelRoleKeys keys, SettingsOrigin origin});

/// The app settings at [origin]: this device's notifier, or a paired device's
/// replica, rebuilt as that document changes — what its projects and chats
/// inherit there.
final appSettingsAtProvider = Provider.autoDispose
    .family<AppSettings, SettingsOrigin>((ref, origin) {
      if (origin.isHere) return ref.watch(appSettingsProvider);
      ref.watch(documentChangedProvider(SettingAddress.app(origin)));
      // A copy: the presets are written through the settings' own setters.
      return _presetsOver(ref.watch(settingsRepoProvider).appAt(origin).copy());
    });

/// What can run models at [origin]: this device's own engines beside the
/// catalog, or a paired device's configured providers read against this
/// build's catalog.
final deviceModelsAtProvider = Provider.autoDispose
    .family<DeviceModels, SettingsOrigin>((ref, origin) {
      if (origin.isHere) return ref.watch(deviceModelsProvider);
      // The replica holds the providers the device last offered, which is
      // what its model settings name; the catalog says what serves what.
      _onCatalogChanged(ref, ref.invalidateSelf);
      final settings = ref.watch(appSettingsAtProvider(origin));
      return DeviceModels(
        serving: [
          for (final config in settings.llmProviders) providerOf(config),
        ],
        // Whether that device cuts utterances is its own microphone pipeline's
        // to say, and it does not travel here; a transcription pick is that
        // device's own, so its providers serve what they serve.
        cutsUtterances: true,
      );
    });

/// The settings of the device [origin] names, with every model resolved to
/// what answers it there.
final resolvedSettingsAtProvider = Provider.autoDispose
    .family<AppSettings, SettingsOrigin>(
      (ref, origin) => origin.isHere
          ? ref.watch(resolvedSettingsProvider)
          : modelRoles.resolve(
              ref.watch(appSettingsAtProvider(origin)),
              ref.watch(deviceModelsAtProvider(origin)),
            ),
    );

/// What the setting at [_ModelRoleAt.keys] shows as picked at its device, see
/// [DeviceModels.here].
final pickedModelProvider = _choiceAtProvider(
  (settings, slot, device) => device.here(slot, slot.of(settings)),
);

/// What Automatic comes to for the setting at [_ModelRoleAt.keys], there.
final automaticModelProvider = _choiceAtProvider(modelRoles.automatic);

/// What [choose] makes of the setting at [_ModelRoleAt.keys] and its device.
ProviderFamily<ModelChoice, _ModelRoleAt> _choiceAtProvider(
  ModelChoice Function(AppSettings, ModelSlot, DeviceModels) choose,
) => Provider.autoDispose.family(
  (ref, at) => choose(
    ref.watch(appSettingsAtProvider(at.origin)),
    modelRoles.slotOf(at.keys),
    ref.watch(deviceModelsAtProvider(at.origin)),
  ),
);

final appSettingsProvider = NotifierProvider<AppSettingsNotifier, AppSettings>(
  AppSettingsNotifier.new,
);

final appDataProvider = Provider<AppData>((ref) {
  return AppData(ref.watch(appConfigProvider));
});

final settingsRepoProvider = Provider<SettingsRepo>(
  (ref) => SettingsRepo(ref.watch(appDataProvider)),
);

/// A token that changes whenever the document its address names does: what a
/// scope at a paired device's origin watches, since no notifier holds it.
/// Auto-disposed with its last watcher: a chat's address is one of its own.
final documentChangedProvider = Provider.autoDispose
    .family<Object, SettingAddress>((ref, at) {
      final data = ref.watch(appDataProvider);
      ref.onDispose(data.watch(at, onChange: ref.invalidateSelf));
      // A fresh token each time, so a page is told whatever changed.
      return Object();
    });

/// Whether Settings draws the advanced settings at their defaults too.
final showAdvancedProvider = Provider<bool>(
  (ref) => ref.watch(appSettingsProvider.select((s) => s.showAdvanced)),
);

/// Whether the start page names commands and agents as chips; selects the
/// field as `AppSettings` has no equality.
final showCommandChipsProvider = Provider<bool>(
  (ref) => ref.watch(appSettingsProvider.select((s) => s.showCommandChips)),
);

/// The provider API keys and the TURN password; overridden in `main` over the
/// platform's secret store.
final appSecretsProvider = Provider<AppSecrets>(
  (ref) => throw UnimplementedError(),
);

/// The hub's [SettingsSync], where the app has a hub: `main` binds it, and
/// a shell without one asks nothing.
final settingsSyncProvider = Provider<SettingsSync?>((ref) => null);

typedef KeyCheck =
    Future<bool> Function(LlmProviderConfig config, String apiKey);

/// Whether a provider accepts a key; throws where it could not be asked.
/// The programs that can answer in a model's place; a test may stand in fakes
/// that run nothing.
final cliProgramsProvider = Provider<List<CliProvider>>(
  (ref) => cliProviderPresets,
);

/// The program [config] runs, its folders named by the entry's id.
CliProvider cliProgramOf(
  List<CliProvider> programs,
  LlmProviderConfig config,
) => programs.firstWhere((c) => c.config.api == config.api).withConfig(config);

/// The account [config] answers from: its program for a CLI, else the
/// provider itself; null for one answering with a key.
AccountProvider? accountOf(
  List<CliProvider> programs,
  LlmProviderConfig config,
) => config.api.isCli
    ? cliProgramOf(programs, config)
    : switch (providerOf(config)) {
        final AccountProvider account => account,
        _ => null,
      };

/// Whether [config] answers from an account signed in to, not a key.
bool hasAccount(LlmProviderConfig config) =>
    config.api.isCli || providerOf(config) is AccountProvider;

final keyCheckProvider = Provider<KeyCheck>(
  (ref) =>
      (config, apiKey) => providerOf(config).checkKey(apiKey),
);

/// How much of each allowance provider [id] has spent; asked again on resume
/// after a minute, sparing Ollama's rate limit.
final providerUsageProvider =
    FutureProvider.family<List<ProviderUsage>, String>((ref, id) {
      final asked = clock.now();
      ref.onResume(() {
        if (clock.now().difference(asked) >= const Duration(minutes: 1)) {
          ref.invalidateSelf();
        }
      });
      return ref.watch(agentBackendProvider).providerUsage(id);
    });

/// The process environment, where a provider's named key is looked for after
/// the settings' own.
final processEnvProvider = Provider<String? Function(String name)>(
  (ref) => processEnv,
);

final backgroundWorkProvider = Provider<BackgroundWork>(
  (ref) => throw UnimplementedError(),
);

final syncHubProvider = Provider<SyncHub>((ref) => throw UnimplementedError());

/// A [ValueListenable] made watchable: Riverpod has nothing that watches one.
mixin ListenableValue<T> on Notifier<T> {
  T bridge(ValueListenable<T> source) {
    void changed() => state = source.value;
    source.addListener(changed);
    ref.onDispose(() => source.removeListener(changed));
    return source.value;
  }
}

/// One of the hub's `ValueNotifier`s, watchable; subclasses name which, so a
/// test can override one without a hub.
abstract class HubValue<T> extends Notifier<T> with ListenableValue<T> {
  ValueListenable<T> of(SyncHub hub);

  @override
  T build() => bridge(of(ref.watch(syncHubProvider)));
}

/// The Remotes half of the sidebar; deliberately separate from
/// [chatListProvider], which stays sync-unaware.
class RemoteChats extends HubValue<List<RemoteChatEntry>> {
  @override
  ValueListenable<List<RemoteChatEntry>> of(SyncHub hub) => hub.remotes;
}

final remoteChatsProvider =
    NotifierProvider<RemoteChats, List<RemoteChatEntry>>(RemoteChats.new);

/// The chats kept here whose files are crossing now, and how far each is.
class CopiesInProgress extends HubValue<Map<String, CopyProgress>> {
  @override
  ValueListenable<Map<String, CopyProgress>> of(SyncHub hub) =>
      hub.copyProgress;
}

final copyProgressProvider =
    NotifierProvider<CopiesInProgress, Map<String, CopyProgress>>(
      CopiesInProgress.new,
    );

/// The mirrored chats whose records are on their way, and how far each is
/// of 100.
class MirrorsLoading extends HubValue<Map<String, int>> {
  @override
  ValueListenable<Map<String, int>> of(SyncHub hub) => hub.mirrorLoads;
}

final mirrorLoadsProvider = NotifierProvider<MirrorsLoading, Map<String, int>>(
  MirrorsLoading.new,
);

/// A mirrored chat's files, on its home device.
final remoteWorkspaceProvider = Provider.family<Workspace, String>(
  (ref, chatId) => ref.watch(syncHubProvider).workspaceOf(chatId),
);

/// Every device this one has paired with, online or not, in one list rather
/// than split between registry and hub.
class PairedDevices extends HubValue<Map<String, PeerState>> {
  @override
  ValueListenable<Map<String, PeerState>> of(SyncHub hub) => hub.peers;
}

final syncPeersProvider =
    NotifierProvider<PairedDevices, Map<String, PeerState>>(PairedDevices.new);

/// What each paired device last said its projects are, by device id.
class DeviceProjects extends HubValue<Map<String, List<String>>> {
  @override
  ValueListenable<Map<String, List<String>>> of(SyncHub hub) =>
      hub.deviceProjects;
}

final deviceProjectsProvider =
    NotifierProvider<DeviceProjects, Map<String, List<String>>>(
      DeviceProjects.new,
    );

/// A paired device's project while something watches it, and only then; null
/// until the device has answered.
class RemoteProjectNotifier extends Notifier<RemoteProject?> {
  RemoteProjectNotifier(this.project);

  final ProjectRef project;

  @override
  RemoteProject? build() {
    final hub = ref.watch(syncHubProvider);
    hub.followProject(project);
    final sub = hub.projectUpdates.where((p) => p == project).listen((_) {
      if (ref.mounted) state = hub.remoteProject(project);
    });
    ref.onDispose(() {
      sub.cancel();
      hub.unfollowProject(project);
    });
    return hub.remoteProject(project);
  }
}

final remoteProjectProvider = NotifierProvider.autoDispose
    .family<RemoteProjectNotifier, RemoteProject?, ProjectRef>(
      RemoteProjectNotifier.new,
    );

/// The single owner of the platform's download slot — see [DownloadHold]. Every
/// catalog's notifier reports through it rather than to [BackgroundWork].
final downloadHoldProvider = Provider<DownloadHold>(
  (ref) => DownloadHold(
    ref.watch(backgroundWorkProvider),
    () => ref.read(translationProvider),
  ),
);

/// Read once in `main` for its effect; it listens to the backend from the
/// moment it exists.
final turnKeepAliveProvider = Provider<TurnKeepAlive>((ref) {
  final keepAlive = TurnKeepAlive(
    ref.watch(agentBackendProvider),
    ref.watch(backgroundWorkProvider),
  );
  ref.onDispose(keepAlive.dispose);
  return keepAlive;
});

final syncKeepAliveProvider = Provider<SyncKeepAlive>((ref) {
  final keepAlive = SyncKeepAlive(
    ref.watch(syncHubProvider),
    ref.watch(backgroundWorkProvider),
    keepAlive: () => ref.read(appSettingsProvider).syncKeepAlive,
  );
  // The keep-alive only hears of the setting when a status moves; the switch
  // itself has to act at once, which is what this listen is for. The
  // subscription dies with the container, as the keep-alive's own does.
  ref.listen(
    appSettingsProvider.select((s) => s.syncKeepAlive),
    (_, _) => keepAlive.refresh(),
  );
  ref.onDispose(keepAlive.dispose);
  return keepAlive;
});

/// Has the hub keep or drop chats as the setting moves. Read once in `main`.
final keepChatsOfflineProvider = Provider<void>((ref) {
  final hub = ref.watch(syncHubProvider);
  ref.listen(
    appSettingsProvider.select((s) => s.keepChatsOffline),
    (_, _) => hub.keepByDefaultChanged(),
  );
});

/// Keeps this device and iCloud up to date with each other, where there is
/// iCloud: at launch, on coming back to the app, and as the settings change.
final cloudSyncProvider = Provider<CloudSync?>((ref) {
  final cloud = ref.watch(syncHubProvider).cloud;
  if (cloud == null) return null;
  ref.listen(
    appSettingsProvider.select((s) => (s.icloudSync, s.deviceName)),
    fireImmediately: true,
    (_, _) => unawaited(cloud.refresh()),
  );
  ref.listen(appHiddenProvider, (_, hidden) {
    if (!hidden) unawaited(cloud.reopened());
  });
  return cloud;
});

/// Whether iCloud Sync keeps a device: see [SyncHub.cloudKeeps].
final cloudKeepsProvider = FutureProvider.autoDispose.family<bool, String>((
  ref,
  deviceId,
) {
  ref.watch(appSettingsProvider.select((s) => s.icloudSync));
  return ref.watch(syncHubProvider).cloudKeeps(deviceId);
});

final autoConnectProvider = Provider<AutoConnect>((ref) {
  final hub = ref.watch(syncHubProvider);
  final autoConnect = AutoConnect(
    peers: hub.peers,
    dial: hub.dial,
    enabled: () => ref.read(appSettingsProvider).syncAutoConnect,
  );
  ref.listen(
    appSettingsProvider.select((s) => s.syncAutoConnect),
    (_, _) => autoConnect.refresh(),
  );
  ref.listen(appHiddenProvider, (_, hidden) {
    if (!hidden) autoConnect.wake();
  });
  ref.onDispose(autoConnect.dispose);
  return autoConnect;
});

final reminderAlarmsProvider = Provider<ReminderAlarms>(
  (ref) => const UnavailableReminderAlarms(),
);

/// The wait before each automatic retry round; a provider so a test can hold
/// the clock.
final retryBackoffProvider = Provider<Backoff>((ref) => exponentialBackoff);

/// Whether the app is out of the user's sight, read outside the widget tree;
/// an `AppLifecycleListener` writes it.
final appHiddenProvider = NotifierProvider<AppHidden, bool>(AppHidden.new);

class AppHidden extends Notifier<bool> {
  @override
  bool build() => false;

  void set(bool hidden) => state = hidden;
}

/// How many times the app has come back to the front, written beside
/// [appHiddenProvider] so readings ask again.
final appResumesProvider = NotifierProvider<AppResumes, int>(AppResumes.new);

class AppResumes extends Notifier<int> {
  @override
  int build() => 0;

  void resumed() => state++;
}

/// The app's clock; tests override it with [Clock.fixed] so date checks do not
/// depend on the wall clock.
final clockProvider = Provider<Clock>((ref) => const Clock());

/// The user's triggers, seeded from disk before the container exists and
/// written through on every change.
class Triggers extends Notifier<List<Trigger>> implements TriggerList {
  Triggers(this._seed);

  final List<Trigger> _seed;
  late FileTriggerStore _store;

  @override
  List<Trigger> build() {
    _store = FileTriggerStore(ref.watch(appConfigProvider));
    return _seed;
  }

  @override
  List<Trigger> get triggers => state;

  @override
  Future<void> write(List<Trigger> triggers) async {
    state = triggers;
    await _store.save(triggers);
  }

  @override
  Future<void> replace(Trigger trigger) => write([
    for (final t in state)
      if (t.id == trigger.id) trigger else t,
  ]);

  /// Adds with its alarm request code assigned, the one place codes are handed
  /// out.
  Future<void> add(Trigger trigger) =>
      write([...state, trigger.copyWith(requestCode: nextRequestCode(state))]);

  Future<void> remove(String id) => write([
    for (final t in state)
      if (t.id != id) t,
  ]);

  /// Registers a trigger for [chatId]; a timer is anchored to this clock, not
  /// the parse's.
  Future<Trigger> registerFor(
    String chatId, {
    required TriggerSource source,
    required String prompt,
    String? name,
    String? member,
  }) async {
    final project = await ref.read(chatRepositoryProvider).projectOf(chatId);
    final now = ref.read(clockProvider).now();
    final anchored = source is TimerSource
        ? TimerSource(duration: source.duration, registeredAt: now)
        : source;
    // Refused where the editor refuses it: a born-disarmed one-shot is a
    // success answer that fires nowhere — see [triggerScheduleProblem].
    final problem = triggerScheduleProblem(anchored, now);
    if (problem != null) {
      throw ArgumentError.value((anchored as ScheduleSource).at, "at", problem);
    }
    final draft = Trigger(
      id: const Uuid().v4(),
      name: name ?? "",
      prompt: prompt,
      source: anchored,
      chatId: chatId,
      member: member,
      project: project,
      byAgent: true,
      nextFireAt: anchored.nextAfter(now),
    );
    await add(draft);
    return draft;
  }

  Future<void> setEnabled(String id, bool enabled) async {
    final at = state.indexWhere((t) => t.id == id);
    if (at < 0) return;
    final trigger = state[at];
    final next = enabled
        ? trigger.source.nextAfter(ref.read(clockProvider).now())
        : null;
    // Disabling disarms it; re-enabling recomputes — a file trigger has
    // nothing on the clock to re-arm, a repeating schedule its next
    // occurrence, a one-shot past its time nothing.
    await replace(
      trigger
          .copyWith(enabled: enabled, clearNextFireAt: true)
          .copyWith(nextFireAt: next),
    );
  }
}

final triggersProvider = NotifierProvider<Triggers, List<Trigger>>(
  () => Triggers(const []),
);

/// Resolves a trigger's path as the turn's file tools would; a chatless
/// trigger's relative base is the project workspace.
String _resolveTriggerPath(
  AppConfig config,
  Shell shell,
  String path,
  String? chatId,
  String? project,
) {
  final chatWorkspace = chatId == null
      ? null
      : config.workspaceDir(chatId, project: project);
  final shared = builtinProjectOf(project)?.sharedWorkspace ?? true;
  // A chatless trigger in a project whose workspace is not shared (the
  // anonymous one — the editor offers it): there is no chat workspace to
  // stand in for the project's, so the project's directory it is.
  final projectWorkspace = shared
      ? config.projectWorkspaceDir(project: project)
      : (chatWorkspace ?? config.projectWorkspaceDir(project: project));
  return resolveWorkspacePath(
    path,
    chatWorkspace ?? projectWorkspace,
    projectWorkspace,
    guestRoot: shell.guestRoot,
    homePath: shell.homeFor(projectWorkspace),
  );
}

final turnSenderProvider = Provider<TurnSender>(
  (ref) => throw UnimplementedError(),
);

/// Puts a chat on screen for [chatIntentsProvider]; overridden in `main`.
final chatPresenterProvider = Provider<ChatPresenter>(
  (ref) => throw UnimplementedError(),
);

/// A turn's state, and its stop, from outside its page.
final turnControlProvider = Provider<TurnControl>(
  (ref) => throw UnimplementedError(),
);

/// The writes behind a chat's row menu.
final chatEditorProvider = Provider<ChatEditor>(
  (ref) => throw UnimplementedError(),
);

/// What Shortcuts can do with chats. See "Shortcuts" in macos/AGENTS.md.
final chatIntentsProvider = Provider<ChatIntents>(
  (ref) => ChatIntents(
    repo: ref.watch(chatRepositoryProvider),
    config: ref.watch(appConfigProvider),
    sender: ref.watch(turnSenderProvider),
    turns: ref.watch(turnControlProvider),
    presenter: ref.watch(chatPresenterProvider),
    editor: ref.watch(chatEditorProvider),
  ),
);

/// Started once beside the sweep timer; it listens to the list from here, so
/// an edit rebuilds every kind's watch.
final triggerManagerProvider = Provider<TriggerManager>((ref) {
  final alarms = ref.watch(reminderAlarmsProvider);
  final manager = TriggerManager(
    kinds: [
      ClockKind(alarms, matchOf: (t) => t.source is ScheduleSource),
      ClockKind(alarms, matchOf: (t) => t.source is TimerSource),
      FileKind(
        fileWatches: createFileWatches(),
        resolve: (trigger, path) async => _resolveTriggerPath(
          ref.read(appConfigProvider),
          ref.read(shellProvider),
          path,
          trigger.chatId,
          trigger.project,
        ),
      ),
    ],
    alarmPort: alarms,
    runner: TriggerRunner(
      repo: ref.watch(chatRepositoryProvider),
      sender: ref.watch(turnSenderProvider),
      alarms: alarms,
      onTriggerFired: (trigger) =>
          ref.read(triggersProvider.notifier).replace(trigger),
      tr: () => ref.read(translationProvider),
      clock: ref.watch(clockProvider),
    ),
    list: ref.watch(triggersProvider.notifier),
    projects: () => ref.read(chatRepositoryProvider).listProjects(),
    tr: () => ref.read(translationProvider),
    clock: ref.watch(clockProvider),
  );
  ref.onDispose(manager.dispose);
  ref.listen(triggersProvider, (_, _) {
    unawaited(manager.reload());
  });
  return manager;
});

final chatRepositoryProvider = Provider<ChatRepository>((ref) {
  // Deliberately not watching appSettingsProvider: the repository reads the
  // settings when it uses them, so changing a default does not rebuild the
  // repository and re-scan every chat off disk.
  final shell = ref.watch(shellProvider);
  final repo = ChatRepository(
    ref.watch(chatStoreProvider),
    ref.watch(agentBackendProvider),
    ref.read(appDataProvider),
    // The library is resolved per project at compose time: the message is
    // composed against the project's library, not an app-wide one — see
    // "Skills and agents" in `packages/entoli_core/lib/model/AGENTS.md`. Read fresh each time
    // rather than captured, so a reload reaches the next message.
    libraryFor: (project) => ref.read(promptLibraryProvider(project)),
    projectFolders: (project) => shell.projectFolders(project: project),
    serverPrompts: McpServerPrompts(ref.watch(mcpServersProvider)),
    modelHere: (pick) => ref
        .read(deviceModelsProvider)
        .serves(modelRoles.slotOf(defaultRole), pick),
  );
  // A rebuilt repository reads sm.json afresh: this one's presses first.
  ref.onDispose(() => unawaited(repo.cards.save()));
  // A phone kills a hidden app without asking, inside the idle save's delay.
  ref.listen(appHiddenProvider, (_, hidden) {
    if (hidden) unawaited(repo.cards.save());
  });
  return repo;
});

/// The chats on disk, in every project, each saying which project it is in.
/// Follows the repository's own changes, so no writer invalidates it.
class ChatList extends AsyncNotifier<List<ChatState>> {
  bool _reloading = false;

  @override
  Future<List<ChatState>> build() async {
    final repo = ref.watch(chatRepositoryProvider);
    final pending = <RepoEvent>[];
    var ready = false;
    void onEvent(RepoEvent event) {
      switch (event) {
        case StateChanged() || Moved() || Deleted() || ProjectsChanged():
          break;
        case Appended() ||
            MetaChanged() ||
            CardStatesChanged() ||
            ProjectSettingsChanged():
          return;
      }
      final chats = state.value;
      if (chats == null) {
        if (state.hasError) {
          unawaited(reload());
        } else {
          pending.add(event);
        }
        return;
      }
      if (!ready) {
        pending.add(event);
        return;
      }
      state = AsyncData(_apply(chats, event));
    }

    final sub = repo.changes.listen(onEvent);
    ref.onDispose(sub.cancel);
    listenSelf((_, next) {
      if (next.hasError) {
        ready = true;
        pending.clear();
        return;
      }
      if (!next.hasValue) return;
      ready = true;
      if (pending.isEmpty) return;
      var chats = next.requireValue;
      for (final event in [...pending]) {
        chats = _apply(chats, event);
      }
      pending.clear();
      state = AsyncData(chats);
    });
    try {
      return await repo.listChats();
    } catch (_) {
      ready = true;
      pending.clear();
      rethrow;
    }
  }

  /// Re-reads after a failed read; a write reports its own event instead.
  Future<void> reload() async {
    if (_reloading) return;
    _reloading = true;
    try {
      state = AsyncData(await ref.read(chatRepositoryProvider).listChats());
    } catch (e, stack) {
      state = AsyncError(e, stack);
    } finally {
      _reloading = false;
    }
  }

  static List<ChatState> _apply(List<ChatState> chats, RepoEvent event) {
    switch (event) {
      case StateChanged(:final state):
        if (isOfflineProject(state.project)) return chats;
        final next = [
          for (final chat in chats)
            if (chat.id != state.id) chat,
          state,
        ]..sort(_newestFirst);
        return next;
      case Moved(:final chatId, :final project):
        if (isOfflineProject(project)) return chats;
        if (!chats.any((chat) => chat.id == chatId)) return chats;
        return [
          for (final chat in chats)
            chat.id == chatId ? chat.copyWith(project: project) : chat,
        ];
      case Deleted(:final chatId):
        if (!chats.any((chat) => chat.id == chatId)) return chats;
        return [
          for (final chat in chats)
            if (chat.id != chatId) chat,
        ];
      case ProjectsChanged(:final deleted):
        if (deleted.isEmpty) return chats;
        if (!chats.any((chat) => deleted.contains(chat.id))) return chats;
        return [
          for (final chat in chats)
            if (!deleted.contains(chat.id)) chat,
        ];
      case Appended() ||
          MetaChanged() ||
          CardStatesChanged() ||
          ProjectSettingsChanged():
        return chats;
    }
  }

  static int _newestFirst(ChatState a, ChatState b) =>
      switch (b.updatedAt.compareTo(a.updatedAt)) {
        0 => a.id.compareTo(b.id),
        final order => order,
      };
}

final chatListProvider = AsyncNotifierProvider<ChatList, List<ChatState>>(
  ChatList.new,
);

/// The named projects that exist; the default project is null and not in it.
final projectListProvider = FutureProvider(
  (ref) => ref.watch(chatRepositoryProvider).listProjects(),
);

/// Whether a models.dev catalog is on hand, fetched this session or cached on
/// disk.
final modelCatalogFetchedProvider = Provider<bool>((ref) {
  _onCatalogChanged(ref, ref.invalidateSelf);
  return ref.watch(modelCatalogRefresherProvider).hasCatalog;
});

/// What models.dev is fetched through, a client per fetch; faked in tests.
final modelsDevClientProvider = Provider<http.Client Function()>(
  (ref) => tlsClient,
);

/// Keeps models.dev's catalog fresh, started once by `main`; the first provider
/// added fetches a stale one.
final modelCatalogRefresherProvider = Provider<ModelCatalogRefresher>((ref) {
  final refresher = ModelCatalogRefresher(
    ref.read(appConfigProvider),
    hasProviders: () => ref.read(appSettingsProvider).llmProviders.isNotEmpty,
    client: ref.read(modelsDevClientProvider),
  );
  ref.listen(appSettingsProvider.select((s) => s.llmProviders.isNotEmpty), (
    was,
    now,
  ) {
    if (now && was == false) unawaited(refresher.refreshIfStale());
  });
  ref.onDispose(refresher.dispose);
  return refresher;
});

/// Asked again when models.dev's catalog arrives or an on-device model is
/// downloaded or deleted.
final availableModelsProvider = FutureProvider<List<ModelOption>>((ref) {
  final listedFrom = ModelCatalog.current;
  _onCatalogChanged(ref, () {
    if (!ModelCatalog.current.sameModelsDev(listedFrom)) ref.invalidateSelf();
  });
  ref.watch(installedLocalModelsProvider);
  return ref.watch(agentBackendProvider).models();
});

/// The window [chatId]'s model runs in, or [participant]'s preferred LLM's
/// where one can run: held to the settings' Total Context and read from the
/// chat's meta.
///
/// A paired device's chat reads the window its home published with the chat's
/// settings, so what is watched there is the copies of the two documents.
final contextWindowProvider = FutureProvider.autoDispose
    .family<int, ({String chatId, String? participant})>((ref, key) async {
      final repo = ref.watch(chatRepositoryProvider);
      final origin = repo.originOf(key.chatId);
      if (origin.isHere) {
        // Rebuilt for Total Context, which the window is held to.
        ref.watch(resolvedSettingsProvider);
        final sub = repo.changes.listen((event) {
          if (event is MetaChanged && event.chatId == key.chatId) {
            ref.invalidateSelf();
          }
        });
        ref.onDispose(sub.cancel);
        _onCatalogChanged(ref, ref.invalidateSelf);
      } else {
        final project = ref.watch(
          remoteChatsProvider.select(
            (chats) => chats
                .where((chat) => chat.chatId == key.chatId)
                .firstOrNull
                ?.state
                .project,
          ),
        );
        ref.watch(documentChangedProvider(SettingAddress.app(origin)));
        ref.watch(
          documentChangedProvider(
            SettingAddress.chat(origin, key.chatId, project: project),
          ),
        );
      }
      return repo.contextWindowOf(key.chatId, participant: key.participant);
    });

/// The same models in one shared order, sorted here rather than rebuilt on
/// every settings keystroke.
final sortedModelsProvider = FutureProvider<List<ModelOption>>((ref) async {
  String name(ModelOption m) => (m.label ?? m.modelId).toLowerCase();
  final models = [...await ref.watch(availableModelsProvider.future)];
  return models..sort((a, b) => name(a).compareTo(name(b)));
});

/// An agent's face by `<agents dir>/<name>.png` or `<name>.avatar.json`, over
/// the same tier walk; auto-disposed as each row would hold one.
final agentPictureProvider = FutureProvider.autoDispose
    .family<AgentFace?, ({String? project, String name})>((ref, key) async {
      ref.watch(promptLibraryProvider(key.project));
      final config = ref.watch(appConfigProvider);
      return readAgentPicture(
        config,
        key.name,
        promptTiers(
          project: key.project,
          settings: ref.watch(settingsRepoProvider),
        ),
      );
    });

final botAvatarPresetsProvider = FutureProvider<List<BotAvatarSpec>>(
  (ref) => loadBotAvatarPresets(rootBundle),
);

/// The Bot Avatar definitions the user imported; removing one takes away
/// nothing an agent wears, as its spec carries a copy.
final importedBotAvatarsProvider =
    AsyncNotifierProvider<ImportedBotAvatars, List<BotAvatarDefinition>>(
      ImportedBotAvatars.new,
    );

class ImportedBotAvatars extends AsyncNotifier<List<BotAvatarDefinition>> {
  late BotAvatarLibrary _library;

  @override
  Future<List<BotAvatarDefinition>> build() {
    _library = BotAvatarLibrary(
      ref.watch(appConfigProvider).fs,
      ref.watch(appConfigProvider).botAvatarsFile,
    );
    return _library.load();
  }

  /// [definitions] in, each replacing an import of the same id.
  Future<void> add(List<BotAvatarDefinition> definitions) async =>
      state = AsyncData(await _library.add(definitions));

  Future<void> remove(String id) async =>
      state = AsyncData(await _library.remove(id));
}

/// A project's own settings from `project.json`; null is the default project.
final projectSettingsProvider =
    NotifierProvider.family<ProjectSettingsNotifier, ProjectSettings, String?>(
      ProjectSettingsNotifier.new,
    );

/// A paired device's project settings, written there; until it answers, the
/// defaults.
final remoteProjectSettingsProvider = NotifierProvider.autoDispose
    .family<ProjectSettingsNotifier, ProjectSettings, ProjectRef>(
      RemoteProjectSettingsNotifier.new,
    );

/// Whether Omada runs in [project], by the one rule [omadaFor] resolves.
final omadaOnProvider = Provider.family<bool, String?>((ref, project) {
  return omadaFor(
    project,
    projectOmada: ref.watch(
      projectSettingsProvider(project).select((s) => s.omada),
    ),
  );
});

/// What the new-chat screen asks over [project]'s badge, empty where nothing
/// is asked.
final emptyChatQuestionProvider = Provider.family<String, String?>((
  ref,
  project,
) {
  final description = project == null
      ? null
      : ref.watch(
          projectSettingsProvider(project).select((s) => s.description),
        );
  return emptyChatQuestionFor(
        ref.watch(translationProvider),
        project,
        description: description,
      ) ??
      "";
});

class ProjectSettingsNotifier extends _DocumentNotifier<ProjectSettings> {
  ProjectSettingsNotifier(this.project);

  final String? project;

  @override
  SettingAddress get address =>
      SettingAddress.project(SettingsOrigin.here, project: project);

  @override
  ProjectSettings current(SettingsRepo repo) => repo.project(project).copy();

  @override
  Future<void> save(ProjectSettings next) =>
      ref.read(chatRepositoryProvider).saveProjectSettings(project, next);

  /// Sets [setting] here, null clearing it to inherit.
  Future<void> put<T extends Object>(Setting<T> setting, T? value) =>
      _update((s) => s.doc.set(setting, value));

  Future<void> putAll(Map<Setting, Object?> values) =>
      _update((s) => s.doc.setAll(values));

  Future<void> setMemory(Tristate value) => _update((s) => s.memory = value);

  /// Whether this project's chats can carry several agents in one round.
  Future<void> setOmada(bool value) => _update((s) => s.omada = value);

  /// The project's default for how its rounds run. Null is sequential.
  Future<void> setOmadaOrdering(OmadaOrdering? value) =>
      _update((s) => s.omadaOrdering = value);

  /// How many handoff generations a round may run here, null for the app
  /// default.
  Future<void> setOmadaMaxGenerations(int? value) =>
      _update((s) => s.omadaMaxGenerations = value);

  /// How many model calls a direct turn may make here, null for the app
  /// default, and `0` removes the limit.
  Future<void> setTurnMaxSteps(int? value) =>
      _update((s) => s.turnMaxSteps = value);

  /// Saves the profile page's tone and citations in one write, as two would
  /// supersede each other.
  Future<void> saveProfileSettings({Tone? tone, bool? citations}) => _update(
    (s) => s
      ..tone = tone
      ..citations = citations,
  );

  /// The project's own command variables, null for none.
  Future<void> setEnvironment(Map<String, String>? environment) =>
      _update((s) => s.environment = environment);

  /// The machine directories this project's commands may write to, beside
  /// the workspace the sandbox grants.
  Future<void> setWritableDirs(List<String> value) =>
      _update((s) => s.writableDirs = value);

  Future<void> setProjectFolder(String? value) =>
      _update((s) => s.projectFolder = value);

  /// Whether this project's commands run under Landlock. Null inherits the
  /// app default.
  Future<void> setProjectSandbox(bool? value) =>
      _update((s) => s.sandbox = value);

  /// What the new-chat screen asks over this project's badge; null is the app
  /// default, empty asks nothing.
  Future<void> setDescription(String? value) =>
      _update((s) => s.description = value);

  /// Overrides the app's temporary-chat TTL here, null inheriting;
  /// re-anchors the project's chats to now.
  Future<void> setTempChatTtl(TempChatTtl? ttl) async {
    await _update((s) => s.tempChatTtl = ttl);
    await reanchor();
  }

  /// Replaces the whole of it, as a paired device sends it; a TTL change
  /// re-anchors.
  Future<void> replace(ProjectSettings next) async {
    final ttlChanged = next.tempChatTtl != state.tempChatTtl;
    await commit(next.copy());
    if (ttlChanged) await reanchor();
  }

  @protected
  Future<void> reanchor() async {
    await ref.read(chatRepositoryProvider).reanchorProjectTtl(project);
  }

  Future<void> _update(void Function(ProjectSettings) change) {
    final next = state.copy();
    change(next);
    return commit(next);
  }
}

/// The same setters over a paired device's project, each change sent there and
/// landing back.
class RemoteProjectSettingsNotifier extends ProjectSettingsNotifier {
  RemoteProjectSettingsNotifier(this.at) : super(at.project);

  final ProjectRef at;

  /// Where its settings are read: its device's replica here, or — with the
  /// device away and a chat of its kept here — the copy's own project, which
  /// is what the chat runs under until the device is back.
  SettingAddress? _address;

  /// [at] at the place its settings are read and written just now: the rows
  /// of its page address the same document as this notifier.
  @override
  SettingAddress get address => _address ?? _onDevice;

  SettingAddress get _onDevice => SettingAddress.project(
    SettingsOrigin.device(at.device!),
    project: at.project,
  );

  /// The base's build, so an echo landing while a write is out is read
  /// once the write is answered rather than under it.
  @override
  ProjectSettings build() {
    _address = _where();
    return super.build();
  }

  SettingAddress _where() {
    final at = this.at;
    final device = at.device!;
    final online =
        ref.watch(syncPeersProvider.select((p) => p[device]?.status)) ==
        PeerStatus.online;
    final kept = ref.watch(
      remoteChatsProvider.select(
        (chats) => chats.any(
          (chat) =>
              chat.kept &&
              chat.deviceId == device &&
              chat.state.project == at.project,
        ),
      ),
    );
    if (!online && kept) {
      return SettingAddress.project(
        SettingsOrigin.here,
        project: OfflineProject(device, at.project ?? defaultProjectDir).name,
      );
    }
    return _onDevice;
  }

  // The home device re-anchors its own chats.
  @override
  Future<void> reanchor() async {}

  /// What its device last said, which a refused write leaves on the page.
  @override
  ProjectSettings current(SettingsRepo repo) =>
      repo.projectAt(address.origin, project: address.project).copy();

  /// Refused or unanswered: the page is told why, and the commit puts back
  /// what the device last said.
  @override
  Future<void> save(ProjectSettings next) async {
    if (await ref.read(syncHubProvider).writeRemoteProject(at, next)
        case final refused?) {
      throw RemoteWriteFailed(refused);
    }
  }
}

/// The one adapter the tools' registry rides over, so a registration lands in
/// the list this process watches.
class ProviderTriggerOwner implements TriggerRegistryOwner {
  ProviderTriggerOwner(this._container);

  final ProviderContainer _container;

  Triggers get _notifier => _container.read(triggersProvider.notifier);

  @override
  Future<List<Trigger>> triggers() async => _notifier.triggers;

  @override
  Future<Trigger> registerFor(
    String chatId, {
    required TriggerSource source,
    required String prompt,
    String? name,
    String? member,
  }) async => _notifier.registerFor(
    chatId,
    source: source,
    prompt: prompt,
    name: name,
    member: member,
  );

  @override
  PromptLibrary libraryFor(String? project) =>
      // The chat-scoped registry checked its member against this; the
      // project's own library is what every mention resolves against.
      _container.read(promptLibraryProvider(project));

  @override
  Future<void> remove(String id) async => _notifier.remove(id);

  /// What the backend holds: one chat's face over this owner.
  TriggerRegistry registryFor(String chatId, String? project) =>
      ChatTriggerRegistry(this, chatId, project);
}
