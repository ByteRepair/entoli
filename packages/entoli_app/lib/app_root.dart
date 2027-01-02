import "dart:async";
import "dart:ui" show AppExitResponse;

import "package:file/local.dart";
import "package:flutter/foundation.dart" show defaultTargetPlatform;
import "package:flutter/material.dart";
import "package:flutter/scheduler.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_riverpod/misc.dart" show Override;
import "core/l10n/translation.dart";
import "package:entoli_core/model/l10n/translation.dart" show Phrase;
import "package:entoli_core/store/chat_files.dart";
import "package:entoli_core/model/config.dart";
import "package:entoli_core/model/migrations.dart" show deleteLeftovers;
import "package:entoli_core/model/log.dart" show logFailure;
import "package:entoli_core/model/app_restart.dart";
import "package:entoli_core/model/app_secrets.dart";
import "package:entoli_core/model/chat_intents.dart" show ChatIntentAction;
import "package:entoli_core/model/intent_action.dart" show IntentRegistry;
import "package:entoli_core/model/app_data.dart" show AppData;
import "package:entoli_core/model/settings/settings_repo.dart"
    show SettingsRepo;
import "package:entoli_core/model/app_settings.dart" show AppSettings;
import "package:entoli_core/model/artifact.dart";
import "package:entoli_core/model/trigger_manager.dart"
    show TriggerRegistryFactory;
import "package:entoli_core/model/delegation.dart" show DelegationFactory;
import "package:entoli_core/model/sub_sessions.dart" show ChildSessions;
import "package:entoli_core/model/project.dart" show everyProject;
import "package:entoli_core/model/prompt_library.dart";
import "package:entoli_core/model/sync/identity.dart";
import "package:sodium/sodium.dart";
import "package:entoli_core/view/theme.dart";
import "package:entoli_core/agent/integrations/device_integrations.dart";
import "package:entoli_core/agent/mcp/auth/mcp_sign_in.dart";
import "package:entoli_core/agent/mcp/mcp_servers.dart";
import "package:entoli_core/agent/mcp/protocol/mcp_session.dart"
    show McpClientInfo;
import "package:entoli_core/agent/llm/providers/provider.dart" show LlmProvider;
import "package:entoli_core/store/prompts/prompt_sources.dart"
    show promptDirsOf;
import "package:entoli_core/view/translation.dart";
import "package:entoli_integrations/entoli_integrations.dart"
    show deviceIntegrations;
import "package:entoli_files/entoli_files.dart"
    show platformBackupHandoff, platformFileHandoff, platformFilePicker;
import "package:entoli_links/entoli_links.dart"
    show InAppSignInPages, PluginLinkLauncher, incomingLinks;
import "package:entoli_menu/entoli_menu.dart" show nativeMenuBar;
import "package:entoli_media/entoli_media.dart" show NativeTools;
import "package:entoli_scanner/entoli_scanner.dart" show PluginCodeScanner;
import "package:entoli_share/entoli_share.dart" show PluginShareSheet;
import "package:entoli_sync_transport/entoli_sync_transport.dart" show RtcLink;
import "package:entoli_shell/entoli_shell.dart"
    show TerminalEnvironment, TerminalSetup, builtInTerminals;
import "package:entoli_webview/entoli_webview.dart" show PluginWebView;
import "package:flutter_localizations/flutter_localizations.dart";

import "app/app_menus.dart";
import "core/platform/artifact_server.dart";
import "core/platform/background_work.dart";
import "core/platform/form_factor.dart" show isApple, isPhone;
import "core/platform/clipboard_files.dart";
import "core/platform/linux_file_type.dart";
import "core/platform/mcp_redirect_server.dart";
import "core/platform/mcp_transports.dart";
import "core/platform/platform.dart" as platform;
import "data/tls.dart";
import "data/backup.dart" show recoverRestore;
import "data/builtin/llm/providers/cli.dart" show CliProvider;
import "data/local/file_trigger_store.dart";
import "data/prompts/bundled_skills.dart";
import "data/sync/crypto.dart";
import "data/sync/file_devices.dart";
import "data/sync/offline_copy.dart";
import "data/sync/sync_hub.dart";
import "package:path/path.dart" as p;
import "app/project_groups.dart" show placeSelectedProjectProvider;
import "app/pull_request_watch.dart" show pullRequestWatchProvider;
import "providers.dart";
import "app/new_chat_draft.dart" show newChatDraftStoreProvider;
import "app/remote_turns.dart";
import "app/settings/mcp_servers.dart"
    show AgentMcpEditor, McpServerLists, mcpServerListsProvider;
import "app/settings_sync.dart";
import "app/update_indicator.dart" show updateStatusProvider;
import "core/app_transcript_bindings.dart";
import "app/chat_edits.dart" show chatEditsProvider;
import "ui/command_intents.dart";
import "ui/routes.dart";
import "app/chat/chat_providers.dart";
import "app/devices/chat.dart";
import "ui/app_shell.dart";
import "app/hosted_chat_turn_sender.dart";
import "app/l10n/language.dart";
import "ui/assistant/incoming_assistant.dart";
import "ui/focus_follows_keyboard.dart";
import "ui/link_opener.dart";
import "ui/incoming_links.dart";
import "ui/share/incoming_shares.dart";
import "ui/triggers/incoming_open.dart";
import "ui/selection.dart";
import "ui/app_routes.dart";

/// Whether the automatic update check has run: it belongs to the process, not
/// to a session, since a restart a restore builds is this process still
/// running and checking it again would download the same release twice — and
/// arm a second exit-waiter on Windows.
var _updateChecked = false;

/// The menu bar's, once per process: it answers the platform's channel.
HostAppMenus? _menus;

/// [own] with [app]'s in place of those for the same providers: a
/// container that binds one twice fails.
@visibleForTesting
List<Override> overridesOver(List<Override> app, List<Override> own) {
  // Riverpod marks `origin` for tests, but it is the only name an
  // override has.
  // ignore: invalid_use_of_visible_for_testing_member
  Object providerOf(Override o) => o.origin;
  final bound = app.map(providerOf).toSet();
  return [
    for (final o in own)
      if (!bound.contains(providerOf(o))) o,
    ...app,
  ];
}

/// Everything the app reads out of the data directory, and the container it is
/// all reached through. One per run of the app — and a second one when a backup
/// is restored: see [AppRoot].
class AppSession {
  AppSession._(
    this.container,
    this._sweep,
    this.overrides,
    this.terminals,
    this._artifacts,
    this._mediaTools,
  );

  final ProviderContainer container;
  final Timer _sweep;

  /// The loopback server artifacts are served from for this session; null if
  /// it could not bind.
  final ArtifactServer? _artifacts;

  /// What the app bound over the session's providers, for the session a
  /// restore starts.
  final List<Override> overrides;

  /// The environments the app carries, for the session a restore starts.
  final List<TerminalEnvironment> terminals;

  /// The bundled libraries this session opened; closed when it goes.
  final NativeTools? _mediaTools;

  /// [overrides] replace the session's own for the same providers. The first
  /// of [terminals] that runs on this device is where commands run.
  static Future<AppSession> start(
    AppRestart relaunch, {
    List<Override> overrides = const [],
    List<TerminalEnvironment>? terminals,
  }) async {
    final mediaFuture = NativeTools.open().then<NativeTools?>(
      (tools) => tools,
      onError: (Object error, StackTrace _) {
        logFailure("media", "cannot open the media library", error);
        return null;
      },
    );
    try {
      return await _start(
        relaunch,
        overrides: overrides,
        terminals: terminals ?? builtInTerminals,
        mediaFuture: mediaFuture,
      );
    } catch (_) {
      (await mediaFuture)?.close();
      rethrow;
    }
  }

  static Future<AppSession> _start(
    AppRestart relaunch, {
    required List<Override> overrides,
    required List<TerminalEnvironment> terminals,
    required Future<NativeTools?> mediaFuture,
  }) async {
    final environment = terminals.firstWhere(
      (t) => t.runsHere,
      orElse: () => throw StateError(
        "None of the app's terminal environments runs on "
        "${defaultTargetPlatform.name}.",
      ),
    );
    // Started here and awaited below: asking the host what confinement it can
    // enforce (a Windows sandbox probe) is a process round trip nothing
    // between depends on.
    final probing = environment.probe();
    // Started here and awaited below: on Android it is a channel round trip
    // that nothing between depends on.
    final cacheDir = platform.cacheDir();
    // Started with it and awaited below for the same reason: laying the tools
    // out is a channel round trip and a handful of symlinks, and nothing
    // between depends on either.
    final tools = cacheDir.then(platform.installBundledTools);
    // A third round trip on the same channel, and the only thing that decides
    // which rootfs a download fetches.
    final abi = platform.deviceAbi();
    // Started here and awaited below: an asset read, and nothing between
    // wants it.
    final version = platform.appVersion();
    // Started here and awaited below: the login shell's PATH, captured once
    // per app run. It is a shell round trip that sources the user's whole
    // profile, so the earlier it starts the more of the startup work above it
    // overlaps — the driver is resolved synchronously per command, so it
    // cannot be asked for there. Null where there is nothing to ask, which
    // leaves the inherited PATH standing.
    final loginPath = platform.captureLoginPath();
    final dataDir = await platform.dataDir();
    // Before anything reads the data directory: a restore leaves its swap's
    // last step to the launch after it.
    await recoverRestore(dataDir, deleteTree: platform.deleteTree);
    final config = await AppConfig.load(
      const LocalFileSystem(),
      dataDir,
      deleteTree: platform.deleteTree,
    );
    // Started here and awaited before the identity load below: the keyring
    // probe is decided once, so the identity's own first read must not race
    // this one, and the mirror the registry reads keys through is filled by
    // the time the container reads the model list.
    final secretStore = platform.createSecretStore(config);
    final secrets = AppSecrets(secretStore);
    final secretsLoaded = secrets.load();
    // Before the library is built: the bundled skills are written from
    // embedded code to a real directory for bash access, and self-healed.
    // The writes land inside the install, between its acquire and its
    // release: the previous launch left these directories read-only.
    final projects = everyProject(await config.projectNames());
    await installBundledSkills(config, platform.readOnlyDirs);
    // Every settings read below goes through this, and the container overrides
    // the provider with the same store: the identity is stamped on it once it
    // is loaded, further down.
    final appData = AppData(config);
    final repo = SettingsRepo(appData);
    // Read-only so a model running bash cannot write to a skill directory: the
    // bundled roots were locked by the install, and this covers every project's
    // user `skills/` and `agents/` beside them, which the app writes only
    // through their managers.
    await Future.wait(
      {
        for (final project in projects)
          ...promptDirsOf(config, project: project, settings: repo),
      }.map(
        (dir) => platform.readOnlyDirs
            .of(dir.path, executable: dir.executable)
            .lock(),
      ),
    );
    final revisions = ArtifactRevisions();
    final store = platform.createChatStore(config, revisions: revisions);
    // One library per project: the default's is the base set every other
    // project inherits, and a project's own overrides same-named default
    // entries for that project alone. Built once at startup so nothing
    // downstream waits on disk; see "Skills and agents" in
    // `packages/entoli_core/lib/model/AGENTS.md`. The builds read independent project dirs, so
    // they overlap rather than serialise.
    final libraries = Map.fromEntries(
      await Future.wait(
        projects.map(
          (project) async => MapEntry(
            project,
            await PromptLibrary.from(
              platform.createPromptSources(
                config,
                project: project,
                settings: repo,
              ),
            ),
          ),
        ),
      ),
    );
    final handoff = platformFileHandoff();
    final cache = await cacheDir;
    final rootfs = platform.createRootfsStore(cache);
    unawaited(
      deleteLeftovers(
        const LocalFileSystem(),
        dataDir: dataDir,
        cacheDir: cache,
        deleteTree: platform.deleteTree,
      ),
    );
    // Started here and awaited below, the way the three above are: it is a
    // channel round trip and a `stat`, and laying the tools out is another —
    // neither needs the other's answer. The backend does need this one, since a
    // provider list composed without it would leave the on-device model out of
    // the first turn after a launch.
    final localEngine = platform.createLocalEngine(cache);
    // Started here and awaited below with the pool: one channel round trip
    // at launch, so the pickers are honest for the whole session rather than
    // after the first turn. Null wherever the model is not this device's to
    // answer with.
    final appleFm = platform.createAppleFm();
    // Null where this build carries no bundled media libraries, and then the
    // pdf, media and image_edit tools are simply not offered. Started in
    // [start] so a failed launch closes the worker, and awaited below with the
    // engine: dlopen and the worker isolate take a moment, and nothing above
    // needs the answer.
    final toolset = await tools;
    final engine = await localEngine;
    final browser = platform.createAgentBrowser(repo, cache);
    final media = await mediaFuture;
    final integrations = DeviceIntegrations(
      config,
      deviceIntegrations(),
      secrets: secrets,
    );
    const launcher = PluginLinkLauncher();
    final mcpSignIn = McpSignIn(
      httpClient: tlsClient(),
      launcher: launcher,
      catcher: const LoopbackMcpRedirectCatcher(),
    );
    // The registry the trigger tools run against, assigned like
    // [settingsHome] is: read only from a running app, after the container
    // exists.
    late final TriggerRegistryFactory triggerRegistry;
    late final DelegationFactory delegation;
    late final Future<void> Function(void Function(AppSettings)) editSettings;
    late final McpServerLists mcpLists;
    // The registry's providers are the container's one list of them.
    late final List<LlmProvider> Function() endpoints;
    // Before the backend, whose registry serves a provider's transcription
    // model only where this platform can cut the microphone into utterances.
    final voiceModels = platform.createVoiceModelStore(cache);
    final voiceMemory = platform.createVoiceMemory(engine);
    final voice = platform.createVoice(voiceModels, cache, voiceMemory);
    final apple = await appleFm;
    await probing;
    final setup = TerminalSetup(
      config: config,
      environment: () => repo.app.environment,
      rootfsId: () => repo.app.rootfsId,
      rootfsStore: rootfs,
      tools: toolset,
      abi: await abi,
      loginPath: await loginPath,
      toolsDir: platform.toolsDir(cache),
      hostToolsDir: platform.hostToolsDirIn(cache),
    );
    final terminal = environment.open(setup);
    final linux = terminal.linux;
    final cliCacheRoot = environment.cliCacheRoot(
      cache: cache,
      dataDir: config.dataDir,
    );
    CliProvider.cacheRoot = cliCacheRoot;
    CliProvider.platformGuest = terminal.cliGuest;
    final mcp = McpServers(
      config: config,
      settings: repo,
      transports: AppMcpTransports(
        secrets: secrets,
        signIn: mcpSignIn,
        guest: terminal.cliGuest,
        workFolder: p.join(cliCacheRoot, "mcp"),
      ),
      client: McpClientInfo(name: "Entoli", version: await version ?? "0"),
      launcher: launcher,
    );
    final backend = platform.createBackend(
      config,
      libraries,
      store,
      settings: repo,
      shell: terminal.shell,
      secrets: secrets,
      triggerRegistry: (chatId, project) => triggerRegistry(chatId, project),
      delegation:
          (
            ref, {
            required project,
            required conversation,
            required compactions,
            required parentChat,
            required participant,
            required omada,
          }) => delegation(
            ref,
            project: project,
            conversation: conversation,
            compactions: compactions,
            parentChat: parentChat,
            participant: participant,
            omada: omada,
          ),
      editSettings: (change) => editSettings(change),
      editMcp: AgentMcpEditor(() => mcpLists, mcp),
      endpoints: () => endpoints(),
      cutsUtterances: voice.hasModelCatalog,
      browser: browser,
      mediaTools: media,
      integrations: integrations,
      mcp: mcp,
    );
    // One instance, shared: the prefill's notification and every other
    // foreground hold go through the same service.
    final foreground = ForegroundService();
    final prefill = platform.createLocalPrefill(
      backend,
      engine,
      foreground,
      repo,
    );
    // All started before any is awaited: a disk scan, a channel round trip and
    // a file check (which also starts the Silero copy), and none needs
    // another's answer.
    final scan = voiceModels.installed();
    final runnable = voice.engines();
    final engines = await voice.systemEngines();
    // A sentinel the device can honour is usable on exactly the same terms as
    // a downloaded model, so it goes in the same set — see [InstalledVoiceModels].
    final picks = voice.nativePicks;
    final system = {
      if (picks case (:final recognition, :final speech)) ...[
        if (engines.recognition) recognition,
        if (engines.speech) speech,
      ],
    };
    final installed = {...await scan, ...system};
    // Read here for the reason the voice models are: the Terminal and On-device
    // pages' rows and the pickers above them are drawn from it, and a scan
    // started when the page opens would draw every row as "not installed"
    // first. Both at once — they are two directories and neither needs the
    // other.
    final scans = await Future.wait([
      rootfs.installed(),
      engine.store.installed(),
    ]);
    final triggers = await FileTriggerStore(config).load();
    // Started before the identity load and awaited below, so the session-bus
    // connect on Linux overlaps it rather than serialising behind it; nothing
    // between depends on the answer.
    final alarms = platform.createReminderAlarms();
    // Started alongside the identity load: on Android it is a channel round
    // trip, and the two overlap rather than serialise.
    final hostname = platform.deviceHostname();
    final cloudBoard = platform.createCloudBoard();
    // The one await of the store's own I/O: the identity is the next reader,
    // and the keyring probe must not be raced by a second first read.
    await secretsLoaded;
    final identity = await SyncIdentity.load(secretStore);
    appData.deviceId = identity.id;
    final crypto = await SyncCrypto.load(await SodiumInit.init(), identity);
    final registry = FileDeviceRegistry(config, secretStore);
    // Assigned two statements down, and read only from a running app — the
    // hub has to exist before the container that overrides its provider.
    late final ProviderContainer settingsHome;
    // Started after the startup awaits, so a startup failure cannot leak it;
    // the opener reads it lazily, after this session is built.
    ArtifactServer? artifactServer;
    final syncHub = SyncHub(
      identity: identity,
      crypto: crypto,
      registry: registry,
      settings: () => settingsHome.read(appSettingsProvider),
      turnPassword: () => secrets.turnPassword,
      lanSignaling: platform.createLanSignaling,
      createLink: RtcLink.create,
      cloudBoard: await cloudBoard,
      hostname: await hostname,
      settingsLedger: FileSettingsLedger(
        config.fs,
        p.join(config.syncDir, "settings"),
      ),
    );
    final container = ProviderContainer(
      overrides: overridesOver(overrides, [
        appTranslationOverride,
        chatStoreProvider.overrideWithValue(store),
        agentBackendProvider.overrideWithValue(backend),
        ...appTranscriptOverrides,
        shellProvider.overrideWithValue(backend.shell),
        appConfigProvider.overrideWithValue(config),
        cacheDirProvider.overrideWithValue(cache),
        appSecretsProvider.overrideWithValue(secrets),
        filePickerProvider.overrideWithValue(platformFilePicker()),
        clipboardFilesProvider.overrideWithValue(createClipboardFiles()),
        // Seed every project's library at startup: each family member gets its
        // own seeded library, so nothing downstream waits on disk.
        promptLibraryProvider.overrideWith2(
          (project) => PromptLibraryNotifier(project, libraries[project]),
        ),
        linkLauncherProvider.overrideWithValue(launcher),
        linkOpenerProvider.overrideWith((ref) {
          final opener = PlatformLinkOpener(
            store,
            launcher,
            const PluginWebView(),
            artifactServer,
            syncHub,
          );
          ref.onDispose(opener.dispose);
          // An open artifact page polls for reloads; bring its server back
          // before it next asks rather than waiting for the next open.
          ref.listen(
            appResumesProvider,
            (_, _) => unawaited(artifactServer?.ensureListening()),
          );
          return opener;
        }),
        appLinksProvider.overrideWithValue(incomingLinks()),
        shareSheetProvider.overrideWithValue(const PluginShareSheet()),
        codeScannerProvider.overrideWithValue(const PluginCodeScanner()),
        marketplaceClientProvider.overrideWithValue(tlsClient()),
        backgroundWorkProvider.overrideWithValue(foreground),
        fileHandoffProvider.overrideWithValue(handoff),
        assistantLaunchProvider.overrideWithValue(
          platform.createAssistantLaunch(),
        ),
        reminderAlarmsProvider.overrideWithValue(await alarms),
        triggersProvider.overrideWith(() => Triggers(triggers)),
        turnSenderProvider.overrideWith((ref) => HostedChatTurnSender(ref)),
        chatPresenterProvider.overrideWith(SelectionChatPresenter.new),
        turnControlProvider.overrideWith(HostedChatTurnControl.new),
        chatEditorProvider.overrideWith((ref) => ref.read(chatEditsProvider)),
        backupHandoffProvider.overrideWithValue(platformBackupHandoff(handoff)),
        appRestartProvider.overrideWithValue(relaunch),
        voiceModelStoreProvider.overrideWithValue(voiceModels),
        voiceProvider.overrideWithValue(voice),
        voiceMemoryProvider.overrideWithValue(voiceMemory),
        voiceEnginesProvider.overrideWithValue(await runnable),
        liveDevicesProvider.overrideWithValue(platform.createLiveDevices()),
        installedVoiceModelsProvider.overrideWith(
          () => InstalledVoiceModels(installed, system: system),
        ),
        rootfsStoreProvider.overrideWithValue(rootfs),
        startupToolsProvider.overrideWithValue(
          platform.createStartupTools(
            config,
            cache,
            terminal: terminal,
            loginPath: await loginPath,
            linuxDir: () => setup.installedOn(linux)?.dir,
            background: foreground,
          ),
        ),
        installedRootfsProvider.overrideWith(
          () => InstalledRootfs(scans.first),
        ),
        linuxHostProvider.overrideWithValue(linux),
        appVersionProvider.overrideWithValue(await version),
        terminalConfinementProvider.overrideWithValue(environment.confinement),
        appUpdateHostProvider.overrideWithValue(
          platform.createAppUpdateHost(cache),
        ),
        if (isPhone)
          signInPagesProvider.overrideWithValue(const InAppSignInPages()),
        appMenusProvider.overrideWithValue(
          isApple
              ? _menus ??= HostAppMenus(nativeMenuBar())
              : const NoAppMenus(),
        ),
        agentBrowserProvider.overrideWithValue(browser),
        deviceIntegrationsProvider.overrideWithValue(integrations),
        mcpServersProvider.overrideWithValue(mcp),
        mcpSignInProvider.overrideWithValue(mcpSignIn),
        localEngineProvider.overrideWithValue(engine),
        appleFmProvider.overrideWithValue(apple),
        launchFailuresProvider.overrideWithValue([
          if (await platform.appleHandshakeFailed())
            Phrase((tr) => tr.models.appleUnanswered),
          if (!engines.answered)
            Phrase((tr) => tr.models.voiceEnginesUnanswered),
        ]),
        localPrefillProvider.overrideWithValue(prefill),
        installedLocalModelsProvider.overrideWith(
          () => InstalledLocalModels(scans.last),
        ),
        syncHubProvider.overrideWithValue(syncHub),
        settingsSyncProvider.overrideWithValue(syncHub.settingsSync),
        appDataProvider.overrideWithValue(appData),
      ]),
    );
    settingsHome = container;
    container.read(appDataProvider).remoteWriter = syncHub;
    triggerRegistry = (chatId, project) =>
        ProviderTriggerOwner(container).registryFor(chatId, project);
    delegation =
        (
          ref, {
          required project,
          required conversation,
          required compactions,
          required parentChat,
          required participant,
          required omada,
        }) => container
            .read(subAgentRoomsProvider)
            .delegationFor(
              ref,
              project: project,
              conversation: conversation,
              compactions: compactions,
              parentChat: parentChat,
              participant: participant,
              omada: omada,
              sessions: ChildSessions(
                container.read(chatRepositoryProvider),
                HostedChatSessionChats(container),
                ref.chatId,
                project,
              ),
            );
    editSettings = container.read(appSettingsProvider.notifier).edit;
    mcpLists = container.read(mcpServerListsProvider);
    endpoints = () => container.read(modelProvidersProvider);
    // Before `ensureReady`, which starts listening: a peer that lands during
    // it would otherwise run the whole handshake against a hub with no
    // repository and be sent no welcome.
    syncHub.attach(
      container.read(chatRepositoryProvider),
      offline: OfflineStorage(
        files: ChatFiles(config, readOnlyDirs: platform.readOnlyDirs),
        ledger: OfflineCopyLedger(config),
        byDefault: () => container.read(appSettingsProvider).keepChatsOffline,
      ),
    );
    await syncHub.loadCopies();
    // Before it too: a peer greeted with no settings to read is offered none.
    container.read(settingsSyncDriverProvider);
    await syncHub.ensureReady();
    container.read(availableModelsProvider);
    container.read(turnKeepAliveProvider);
    // Each read once to set going: they listen for the container's life.
    container.read(syncKeepAliveProvider);
    container.read(autoConnectProvider);
    container.read(cloudSyncProvider);
    container.read(keepChatsOfflineProvider);
    container.read(remoteTurnDriverProvider);
    container.read(localPrefillTriggerProvider);
    container.read(pullRequestWatchProvider);
    container.listen(placeSelectedProjectProvider, (_, _) {});
    container.listen(startupToolsInstallProvider, (_, _) {});
    // After every port it reaches is bound: an action can be waiting on the
    // platform side for this, having launched the app itself.
    platform.listenForIntents(
      IntentRegistry([
        ...ChatIntentAction.over(container.read(chatIntentsProvider)),
        ...CommandIntent.all(container.read(commandScopeProvider)),
      ]),
    );
    // The automatic update check, started and not awaited: the release tag is
    // a network round trip and a newer build a download, and startup must not
    // wait on either. Once per process — see [_updateChecked]. Nothing the
    // check does disturbs this process — see "Putting the update in place" in
    // packages/entoli_app/lib/core/platform/AGENTS.md — so its timing is the
    // network's to decide.
    if (!_updateChecked) {
      _updateChecked = true;
      unawaited(
        container
            .read(appUpdateHostProvider)
            .check(
              version: container.read(appVersionProvider),
              enabled: container.read(appSettingsProvider).autoUpdate,
              onStatus: container.read(updateStatusProvider.notifier).report,
            ),
      );
      // Beside it, and once per process for the same reason.
      if (LinuxFileType.forThisProcess() case final fileType?) {
        unawaited(fileType.register());
      }
    }
    unawaited(container.read(modelCatalogRefresherProvider).start());
    // Sweep expired temporary chats on startup, then every 30 minutes; the
    // timer dies with the session, and the currently-open chat is handled by
    // the on-open prompt.
    Future<void> sweep() => container
        .read(chatRepositoryProvider)
        .sweepExpired(exceptId: container.read(selectedChatIdProvider));
    await sweep();
    // Started, not awaited: catch-up can run turns, and startup must not wait
    // on a model. Whatever it finds overdue was already stamped fired.
    unawaited(container.read(triggerManagerProvider).start());
    // What background work reported before the last launch went wakes its
    // chat, which nothing else would open.
    // A restore may have let this session go by the time it answers.
    unawaited(
      container
          .read(chatRepositoryProvider)
          .chatsOwedAWake()
          .then((ids) {
            for (final id in ids) {
              container.read(container.read(heldChatProvider(id)).view);
            }
          })
          .catchError((Object e) {
            logFailure("inbox", "could not wake chats at launch", e);
          }),
    );
    try {
      artifactServer = await ArtifactServer.start(
        config: config,
        revisions: revisions,
      );
    } catch (e) {
      logFailure("artifact", "could not start the artifact server", e);
    }
    return AppSession._(
      container,
      Timer.periodic(const Duration(minutes: 30), (_) => unawaited(sweep())),
      overrides,
      terminals,
      artifactServer,
      media,
    );
  }

  /// Everything of this session that writes: a running turn holds a subprocess
  /// and the sweep deletes chats, both stopped before the container holding
  /// them goes.
  Future<void> dispose() async {
    _sweep.cancel();
    final repo = container.read(chatRepositoryProvider);
    final newChatDrafts = container.read(newChatDraftStoreProvider);
    await container.read(syncHubProvider).dispose();
    // Before the backend is told to stop, which would abort them.
    await interruptLiveTurns(container);
    await container.read(agentBackendProvider).shutdown();
    _mediaTools?.close();
    await repo.cards.save();
    // Before the container goes: each is a subprocess holding a gigabyte of the
    // phone's memory, and nothing else would ever kill them.
    await container.read(localEngineProvider).stopAll();
    // Left running, it holds the profile the next launch's browser needs.
    await container.read(agentBrowserProvider).close(why: "The app quit.");
    // A local server is a program of the user's machine, left behind
    // otherwise.
    await container.read(mcpServersProvider).closeAll();
    await _artifacts?.stop();
    container.dispose();
    // The sessions queued their drafts while the container went; let them land
    // before a backup restore swaps the data directory.
    await repo.flushDrafts();
    await newChatDrafts.flush();
  }
}

/// What the container is handed in place of the root, which does not exist yet
/// when the first session is built. Filled in on the root's first frame, and
/// nothing can ask for a restart before there is a button to press.
class AppRelaunch implements AppRestart {
  Future<void> Function({Future<void> Function()? whileStopped})? onRestart;

  /// Unwired, nothing happens — including [whileStopped], so a restore cannot
  /// delete the data directory and then find there is nobody to rebuild it.
  @override
  Future<void> restart({Future<void> Function()? whileStopped}) async =>
      onRestart?.call(whileStopped: whileStopped);
}

/// The app, and the ability to build it again. A restart here is a second
/// [AppSession] swapped in and the first thrown away — which is what a restored
/// backup needs and nothing else does. See `model/app_restart.dart` for why
/// that rather than telling each holder to look afresh.
class AppRoot extends StatefulWidget {
  const AppRoot({super.key, required this.session, required this.relaunch});

  final AppSession session;
  final AppRelaunch relaunch;

  @override
  State<AppRoot> createState() => _AppRootState();
}

class _AppRootState extends State<AppRoot> {
  late AppSession? _session = widget.session;

  @override
  void initState() {
    super.initState();
    widget.relaunch.onRestart = _restart;
  }

  Future<void> _restart({Future<void> Function()? whileStopped}) async {
    final old = _session!;
    try {
      if (whileStopped != null) {
        // Down to nothing first: what runs here replaces the files the session
        // was built from, so a check that nothing is writing would be a check
        // against writers it does not know about.
        setState(() => _session = null);
        await SchedulerBinding.instance.endOfFrame;
        await old.dispose();
        await whileStopped();
      }
    } finally {
      // Even after a failed restore: with no session the app is a spinner
      // until it is killed.
      final next = await AppSession.start(
        widget.relaunch,
        overrides: old.overrides,
        terminals: old.terminals,
      );
      if (!mounted) {
        await next.dispose();
      } else {
        setState(() => _session = next);
        // After the frame that takes the old tree down: disposing a container
        // the widgets reading it are still mounted against is disposing it
        // under them.
        if (whileStopped == null) {
          WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = _session;
    // Only between stopping and starting, which is a restore replacing the
    // files a session would be built from.
    if (session == null) return const _Stopped();
    return UncontrolledProviderScope(
      // Keyed on the session, so a restart builds the tree again rather than
      // reusing state that was reading the container being thrown away.
      key: ObjectKey(session),
      container: session.container,
      child: AgentChatApp(onExit: session.dispose),
    );
  }
}

/// The theme is fixed, so each brightness's is built once.
final _light = entoliTheme(Brightness.light);
final _dark = entoliTheme(Brightness.dark);

/// The app with no session behind it. Themed by hand: the palette is a setting,
/// and reading it is what there is nothing to read from here.
class _Stopped extends StatelessWidget {
  const _Stopped();

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: appTitle,
    theme: _light,
    darkTheme: _dark,
    home: const Scaffold(body: Center(child: CircularProgressIndicator())),
  );
}

class AgentChatApp extends ConsumerStatefulWidget {
  const AgentChatApp({super.key, required this.onExit});

  /// A running turn holds a subprocess; exiting without this leaves it behind.
  final Future<void> Function() onExit;

  @override
  ConsumerState<AgentChatApp> createState() => _AgentChatAppState();
}

class _AgentChatAppState extends ConsumerState<AgentChatApp>
    with WidgetsBindingObserver {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _lifecycle = AppLifecycleListener(
      onExitRequested: () async {
        await widget.onExit();
        return AppExitResponse.exit;
      },
      // What a turn failure notification is gated on, written where the state
      // is known for the app's whole life rather than asked per chat.
      onStateChange: (state) {
        ref
            .read(appHiddenProvider.notifier)
            .set(
              state == AppLifecycleState.hidden ||
                  state == AppLifecycleState.detached,
            );
        if (state == AppLifecycleState.resumed) {
          ref.read(appResumesProvider.notifier).resumed();
          // A phone's system closes a suspended app's listener.
          unawaited(
            ref
                .read(syncHubProvider)
                .relisten()
                .catchError(
                  (Object e) => logFailure("sync", "no listener on resume", e),
                ),
          );
        }
      },
    );
  }

  @override
  void didChangeLocales(List<Locale>? locales) {
    if (locales != null) {
      ref.read(deviceLanguagesProvider.notifier).changed(locales);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Narrowed rather than the settings object: without the `select`,
    // adding a provider or editing an environment variable would rebuild the
    // whole app under the user.
    final mode = ref.watch(appSettingsProvider.select((s) => s.appTheme.mode));
    return MaterialApp(
      title: appTitle,
      theme: _light,
      darkTheme: _dark,
      themeMode: mode,
      locale: Locale(ref.watch(languageProvider).code!),
      supportedLocales: TranslationDelegate.locales,
      localizationsDelegates: [
        const TranslationDelegate(),
        ...GlobalMaterialLocalizations.delegates,
      ],
      onGenerateRoute: appRoute,
      navigatorObservers: [ref.read(appRoutesProvider)],
      // All wrapped rather than folded into the shell: what another app
      // shared, an entoli:// link and the assistant gesture all have to be
      // offered over whatever is on screen, which wants a Navigator below here;
      // and the keyboard is the app's to answer for.
      home: const FocusFollowsKeyboard(
        child: IncomingAssistant(
          child: IncomingShares(
            child: IncomingLinks(child: IncomingTriggerOpen(child: AppShell())),
          ),
        ),
      ),
    );
  }
}
