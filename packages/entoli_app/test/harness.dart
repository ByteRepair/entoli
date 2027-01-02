import "dart:async";
import "dart:convert";
import "dart:io";

import "package:file/memory.dart";

import "package:file/local.dart";
import "package:entoli_app/app/voice/voice_slots.dart";
import "package:entoli_app/app/app_menus.dart";
import "package:entoli_app/app/first_run.dart"
    show SetupSource, builtInSetupSources, setupSourcesProvider;
import "package:clock/clock.dart";
import "package:flutter/gestures.dart" show PointerDeviceKind;
import "package:flutter/material.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:re_editor/re_editor.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_riverpod/misc.dart" show Override;
import "package:collection/collection.dart";
import "package:http/http.dart" as http;
import "package:path/path.dart" as p;
import "package:entoli_core/model/settings/settings_merge.dart";
import "package:entoli_core/model/l10n/translation.dart" show Phrase;
import "package:entoli_core/agent/integrations/device_integrations.dart";
import "package:entoli_core/agent/integrations/integration.dart";
import "package:http/testing.dart" show MockClient;
import "package:entoli_core/model/config.dart";
import "package:entoli_app/data/local/local_instance.dart";
import "package:entoli_app/data/local/local_prefill.dart";
import "package:entoli_shell/entoli_shell.dart";
import "package:entoli_core/store/file_chat_store.dart";
import "package:entoli_app/data/local/llama_engine.dart";
import "package:entoli_app/data/local/local_engine.dart";
import "package:entoli_app/data/local/startup_tools.dart";
import "package:entoli_app/data/sync/peers.dart" show PeerState, PeerStatus;
import "package:entoli_app/data/sync/sync_hub.dart"
    show FileSettingsLedger, RemoteChatEntry, RemoteProject, SyncHub;
import "package:entoli_core/model/local_model.dart" show localProviderId;
import "package:entoli_core/model/model_budget.dart";
import "package:entoli_core/model/confinement.dart";
import "package:entoli_core/model/sync/devices.dart";
import "package:entoli_core/model/sync/cloud_board.dart";
import "package:entoli_core/model/sync/identity.dart";
import "package:entoli_core/model/sync/peer_link.dart";
import "package:entoli_core/model/sync/relay_signaling.dart";
import "package:entoli_core/model/workspace.dart" show Workspace;
import "package:entoli_core/model/agent_backend.dart";
import "package:entoli_core/model/agent_browser.dart";
import "package:entoli_core/model/app_secrets.dart";
import "package:entoli_core/model/app_data.dart";
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/app_update.dart";
import "package:entoli_core/model/project_settings.dart";
import "package:entoli_app/ui/widgets/prompt_field.dart";
import "package:entoli_core/model/chat_log.dart";
import "package:entoli_core/model/chat_meta.dart";
import "package:entoli_core/model/settings/address.dart";
import "package:entoli_core/model/settings/origin.dart";
import "package:entoli_core/model/settings/settings_repo.dart";
import "package:entoli_core/model/chat_repository.dart";
import "package:entoli_core/model/chat_store.dart";
import "package:entoli_core/model/llm_provider.dart";
import "package:entoli_core/model/model_registry.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_app/app/settings/scope.dart" show ProjectAddress;
import "package:entoli_app/ui/settings/project_prompts_page.dart";
import "package:entoli_app/ui/settings/providers_editor.dart"
    show ProvidersEditorPage;
import "package:entoli_core/model/room/room_state.dart";
import "package:entoli_core/transcript/activity.dart" show TranscriptHandOff;
import "package:entoli_core/transcript/transcript.dart" show TranscriptRow;
import "package:entoli_core/view/chat/activity/card.dart"
    show transcriptHandOffProvider;
import "package:entoli_core/view/chat/widgets/transcript_row.dart"
    show TranscriptRowView;
import "package:entoli_core/model/room/turn.dart"
    show Backoff, exponentialBackoff;
import "package:entoli_app/core/app_transcript_bindings.dart";
import "package:entoli_app/ui/widgets/resettable_field.dart"
    show LabelledField, ResettableSwitch;
import "package:entoli_app/ui/app_routes.dart";
import "package:entoli_app/ui/routes.dart";
import "package:entoli_app/ui/widgets/model_picker.dart";
import "package:entoli_core/model/prompt_library.dart";
import "package:entoli_core/model/trigger.dart";
import "package:entoli_core/model/shell.dart";
import "package:entoli_core/model/temp_chat_ttl.dart";
import "package:entoli_core/model/voice.dart";
import "package:entoli_core/model/voice_model.dart"
    show VoiceEngine, sherpaEngines;
import "package:entoli_core/model/project.dart" show ProjectRef;
import "package:entoli_app/data/builtin/llm/providers/presets.dart"
    show CliProvider, GrokProvider, llmProviderPresets;
import "package:entoli_app/data/local/apple_fm.dart" show AppleFm;
import "package:entoli_app/providers.dart";
import "package:entoli_app/app/chat/chat_providers.dart";
import "package:entoli_app/app/l10n/language.dart";
import "package:entoli_app/app/sidebar/sidebar_data.dart";
import "package:entoli_app/app/sidebar/sidebar_provider.dart";
import "package:entoli_app/ui/chat/chat_page.dart";
import "package:entoli_app/ui/chat/widgets/composer.dart";
import "package:entoli_core/view/chat/widgets/message_bubble.dart";
import "package:entoli_app/ui/focus_follows_keyboard.dart";
import "package:entoli_app/ui/settings/settings_page.dart";
import "package:entoli_app/ui/selection.dart";
import "package:entoli_core/view/theme.dart";
import "package:entoli_core/view/widgets/decorative_motion.dart";
import "package:entoli_app/ui/settings/settings_category.dart";
import "package:entoli_core/model/rootfs.dart";

import "fakes.dart";
import "tracked_disk.dart";

/// The shell a test gets by default: a real host shell where the test pretends
/// to be a phone — any [LinuxHost] but a desktop's — and `UnavailableShell`
/// otherwise. The terminal settings page gates on `canRunCommands`, so a phone
/// test has to answer true the way the real one would.
Shell _defaultShell(LinuxHost linux) => linux.hasHostShell
    ? const UnavailableShell()
    : LocalShell(environment: () => const {});

/// The fixed "now" every test runs under, picked before every reminder fire
/// date the suite uses so a trigger due "today" stays due.
final _testNow = DateTime(2026, 7, 1, 12);

/// The wait before a turn's retry round, which a test sets rather than waits
/// out.
class TestRetry {
  Backoff wait = exponentialBackoff;

  Future<void> call(int round, Future<void> stopped) => wait(round, stopped);
}

class TestApp {
  TestApp._({
    required this.config,
    required this.retry,
    required this.secrets,
    required this.backend,
    required this.chooser,
    required this.clipboard,
    required this.handoff,
    required this.assistant,
    required this.reminderAlarms,
    required this.backups,
    required this.restart,
    required this.store,
    required this.linkOpener,
    required this.voice,
    required this.liveDevices,
    required this.voiceModels,
    required this.rootfs,
    required this.localModels,
    required this.localRuntime,
    required this.prefill,
    required this.work,
    required this.subAgents,
    required this.container,
  });

  /// The secrets the app's notifier writes into, exposed so a test can assert
  /// on what a settings save stored.
  final AppSecrets secrets;

  /// [store] defaults to the real one over a temp directory; pass a
  /// [FakeChatStore] where the subject is which records a turn wrote.
  factory TestApp.create({
    List<Override> overrides = const [],
    PromptLibrary? library,
    AppUpdateHost updateHost = const UnavailableAppUpdateHost(),
    AppMenus menus = const NoAppMenus(),
    ChatStore? store,
    AppData? data,
    Shell? shell,
    FakeFileHandoff? handoff,
    Stream<Uri> links = const Stream.empty(),
    FakeVoice? voice,
    FakeReminderAlarms? reminderAlarms,
    List<Trigger> triggers = const [],
    Set<String> voiceModels = const {},
    NativeVoiceEngines nativeVoice = NativeVoiceEngines.none,
    Set<VoiceEngine> voiceEngines = const {
      ...sherpaEngines,
      VoiceEngine.tinyasr,
    },
    bool assistantGesture = true,
    Set<String> linuxes = const {},
    LinuxHost linuxHost = const NoLinux(),
    Confinement hostConfinement = Confinement.none,
    Set<String> localModels = const {},
    FakeLocalRuntime? localRuntime,
    ModelBudget localBudget = const ModelBudget.unknown(),
    DeviceMemory? deviceMemory,
    bool localEngineMissing = false,
    bool prefill = false,
    List<RemoteChatEntry> remotes = const [],
    Map<String, ChatViewState> mirrors = const {},
    Map<ProjectRef, RemoteProject> remoteProjects = const {},
    Workspace? remoteWorkspace,
    SyncHub? hub,
    Clock? clock,
    http.Client? marketplaceClient,
    bool modelCatalogCached = true,
    http.Client? modelsDev,
    bool? showAdvanced = true,
    Future<bool> Function(String apiKey)? acceptsKey,
    AgentBrowser Function(AppConfig config)? browser,
    List<Integration> integrations = const [],
    List<CliProvider>? clis,
    AppleFm? appleFm,
    List<Phrase> launchFailures = const [],
    AppConfig? config,
    List<SetupSource> setupSources = builtInSetupSources,
  }) {
    config ??= tempConfig();
    data ??= AppData(config);
    if (modelCatalogCached) {
      seedCatalog([
        ...testProviderModels,
        ...FakeBackend().modelList,
        // Its defaults, described as models.dev would.
        for (final id in [
          testProvider.defaultModelId!,
          testProvider.defaultLightModelId!,
        ])
          ModelOption(providerId: testProviderId, modelId: id),
        // Every preset's suggestions, as models.dev describes them.
        for (final p in llmProviderPresets)
          for (final id in {
            ?p.config.defaultModelId,
            ?p.config.defaultLightModelId,
          })
            if (p.config.catalogId case final catalog?)
              ModelOption(providerId: catalog, modelId: id),
      ]);
    }
    final backend = FakeBackend();
    final subAgents = <String, FakeSubAgents>{};
    final chooser = FakeFilePicker();
    final clipboard = FakeClipboardFiles();
    final files = handoff ?? FakeFileHandoff();
    final assist = FakeAssistantLaunch(hasGesture: assistantGesture);
    final alarms = reminderAlarms ?? FakeReminderAlarms(available: false);
    final backups = FakeBackupHandoff();
    addTearDown(backups.dispose);
    final restart = FakeAppRestart();
    // One store for the whole test: the app's settings and the chats' logs are
    // read and written through the same one, as they are in the app.
    final chats = store ?? FileChatStore(config);
    final linkOpener = FakeLinkOpener();
    final speech = voice ?? FakeVoice();
    final liveDevices = FakeLiveDevices();
    final models = FakeVoiceModelStore(installed: voiceModels);
    final linux = FakeRootfsStore(installed: linuxes);
    final onDevice = FakeLocalModelStore(installed: localModels);
    final runtime = localRuntime ?? FakeLocalRuntime();
    final LocalEngine engine = localRuntime != null
        ? LlamaEngine(
            runtime,
            onDevice,
            // A bare budget stands for a launch that measured it alone.
            launch:
                deviceMemory ??
                DeviceMemory(
                  total: localBudget.bytes ?? 0,
                  budget: localBudget,
                  readings: const [],
                ),
            memory: () async => deviceMemory,
          )
        : NoLocalEngine(missingFromBuild: localEngineMissing);
    final work = FakeBackgroundWork();
    // The real one over the two fakes it sits between.
    final warmUp = prefill
        ? LocalPrefill(engine: engine, background: work, warmup: testWarmup())
        : null;
    // The ids come from the fake voice's own `nativePicks`, so a fake made for
    // an iPhone seeds Apple's.
    final system = {
      if (nativeVoice.recognition) speech.nativePicks.recognition,
      if (nativeVoice.speech) speech.nativePicks.speech,
    };
    // The real one over an in-memory store: what a settings page reads back
    // after it writes is [AppSecrets]'s own.
    final appSecrets = AppSecrets(FakeSecretStore());
    GrokProvider.platformSecrets = appSecrets;
    final retry = TestRetry();
    final app = TestApp._(
      config: config,
      retry: retry,
      secrets: appSecrets,
      backend: backend,
      chooser: chooser,
      clipboard: clipboard,
      handoff: files,
      assistant: assist,
      reminderAlarms: alarms,
      backups: backups,
      restart: restart,
      store: chats,
      linkOpener: linkOpener,
      voice: speech,
      liveDevices: liveDevices,
      voiceModels: models,
      rootfs: linux,
      localModels: onDevice,
      localRuntime: runtime,
      prefill: warmUp,
      work: work,
      subAgents: subAgents,
      container: ProviderContainer(
        overrides: [
          setupSourcesProvider.overrideWithValue(setupSources),
          appTranslationOverride,
          chatStoreProvider.overrideWithValue(chats),
          appDataProvider.overrideWithValue(data),
          agentBackendProvider.overrideWithValue(backend),
          retryBackoffProvider.overrideWithValue(retry.call),
          chatSubAgentsProvider.overrideWith(
            (ref, chatId) => subAgents.putIfAbsent(chatId, FakeSubAgents.new),
          ),
          ...appTranscriptOverrides,
          shellProvider.overrideWithValue(shell ?? _defaultShell(linuxHost)),
          appConfigProvider.overrideWithValue(config),
          cacheDirProvider.overrideWithValue(
            p.join(p.dirname(config.dataDir), "entoli-cache"),
          ),
          if (appleFm != null) appleFmProvider.overrideWithValue(appleFm),
          launchFailuresProvider.overrideWithValue(launchFailures),
          // Installed and signed in unless a test says otherwise, and running
          // nothing either way.
          cliProgramsProvider.overrideWithValue(
            clis ?? [FakeCli.claude(), FakeCli.codex()],
          ),
          if (browser != null)
            agentBrowserProvider.overrideWithValue(browser(config)),
          deviceIntegrationsProvider.overrideWithValue(
            DeviceIntegrations(config, integrations, secrets: appSecrets),
          ),
          appSecretsProvider.overrideWithValue(appSecrets),
          filePickerProvider.overrideWithValue(chooser),
          clipboardFilesProvider.overrideWithValue(clipboard),
          promptLibraryProvider.overrideWith2(
            (project) =>
                PromptLibraryNotifier(project, library ?? testLibrary()),
          ),
          appUpdateHostProvider.overrideWithValue(updateHost),
          appMenusProvider.overrideWithValue(menus),
          fileHandoffProvider.overrideWithValue(files),
          assistantLaunchProvider.overrideWithValue(assist),
          appLinksProvider.overrideWithValue(links),
          reminderAlarmsProvider.overrideWithValue(alarms),
          triggersProvider.overrideWith(() => Triggers(triggers)),
          turnSenderProvider.overrideWithValue(FakeTurnSender()),
          // Pinned so a trigger's fire time is not judged against the wall
          // clock the suite happens to run on.
          clockProvider.overrideWithValue(clock ?? Clock.fixed(_testNow)),
          backupHandoffProvider.overrideWithValue(backups),
          appRestartProvider.overrideWithValue(restart),
          linkOpenerProvider.overrideWithValue(linkOpener),
          linkLauncherProvider.overrideWithValue(FakeLinkLauncher()),
          shareSheetProvider.overrideWithValue(FakeShareSheet()),
          codeScannerProvider.overrideWithValue(FakeCodeScanner()),
          // Nothing here reaches a provider: a key is accepted unless the test
          // says otherwise, and no variable is set.
          keyCheckProvider.overrideWithValue(
            (_, key) => acceptsKey?.call(key) ?? Future.value(true),
          ),
          processEnvProvider.overrideWithValue((_) => null),
          marketplaceClientProvider.overrideWithValue(
            marketplaceClient ?? http.Client(),
          ),
          modelsDevClientProvider.overrideWithValue(
            () =>
                modelsDev ??
                MockClient((_) async => http.Response("offline", 503)),
          ),
          if (showAdvanced != null)
            showAdvancedProvider.overrideWithValue(showAdvanced),
          voiceProvider.overrideWithValue(speech),
          voiceEnginesProvider.overrideWithValue(voiceEngines),
          liveDevicesProvider.overrideWithValue(liveDevices),
          voiceModelStoreProvider.overrideWithValue(models),
          // Seeded the way the app seeds it, before the first frame: see
          // [InstalledVoiceModels].
          installedVoiceModelsProvider.overrideWith(
            () => InstalledVoiceModels({
              ...voiceModels,
              ...system,
            }, system: system),
          ),
          rootfsStoreProvider.overrideWithValue(linux),
          startupToolsProvider.overrideWithValue(const NoStartupTools()),
          installedRootfsProvider.overrideWith(() => InstalledRootfs(linuxes)),
          localEngineProvider.overrideWithValue(engine),
          localPrefillProvider.overrideWithValue(warmUp),
          installedLocalModelsProvider.overrideWith(
            () => InstalledLocalModels(localModels),
          ),
          linuxHostProvider.overrideWithValue(linuxHost),
          terminalConfinementProvider.overrideWithValue(hostConfinement),
          appVersionProvider.overrideWithValue(testAppVersion),
          backgroundWorkProvider.overrideWithValue(work),
          if (hub != null) syncHubProvider.overrideWithValue(hub),
          remoteChatsProvider.overrideWith(() => FakeRemoteChats(remotes)),
          if (hub == null) ...[
            copyProgressProvider.overrideWith(FakeCopiesInProgress.new),
            mirrorLoadsProvider.overrideWith(FakeMirrorsLoading.new),
          ],
          // What the hub would say of the devices [remotes] are from.
          if (hub == null) ...[
            syncPeersProvider.overrideWith(
              () => FakePairedDevices({
                for (final r in remotes)
                  r.deviceId: PeerState(
                    deviceId: r.deviceId,
                    name: r.deviceName,
                    status: r.online ? PeerStatus.online : PeerStatus.offline,
                  ),
              }),
            ),
            deviceProjectsProvider.overrideWith(
              () => FakeDeviceProjects({
                for (final r in remotes)
                  r.deviceId: [
                    for (final o in remotes)
                      if (o.deviceId == r.deviceId && o.state.project != null)
                        o.state.project!,
                  ],
              }),
            ),
          ],
          if (remoteWorkspace != null)
            remoteWorkspaceProvider.overrideWith((ref, id) => remoteWorkspace),
          mirrorChatSourceProvider.overrideWith(
            (ref, id) => FixedChatSource(mirrors[id] ?? ChatViewState()),
          ),
          if (hub == null)
            remoteProjectProvider.overrideWith2(
              (project) => FakeRemoteProject(project, remoteProjects),
            ),
          ...overrides,
        ],
      ),
    );
    // A pick resolves against the providers the gates read, as the app's
    // registry does.
    backend
      ..providers = (() => app.container.read(modelProvidersProvider))
      ..cutsUtterances = speech.hasModelCatalog;
    return app;
  }

  final AppConfig config;
  final TestRetry retry;
  final FakeBackend backend;

  /// Each chat's sub-agents at work, set by a test the way a turn would.
  final Map<String, FakeSubAgents> subAgents;

  FakeSubAgents subAgentsOf(String chatId) =>
      subAgents.putIfAbsent(chatId, FakeSubAgents.new);
  final FakeFilePicker chooser;
  final FakeClipboardFiles clipboard;
  final FakeFileHandoff handoff;
  final FakeAssistantLaunch assistant;

  /// The clock a trigger is set against. Default unavailable, which is every
  /// platform but Android.
  final FakeReminderAlarms reminderAlarms;
  final FakeBackupHandoff backups;
  final FakeAppRestart restart;
  final ChatStore store;
  final FakeLinkOpener linkOpener;
  final FakeVoice voice;

  /// What a realtime conversation's calls are made on.
  final FakeLiveDevices liveDevices;
  final FakeVoiceModelStore voiceModels;
  final FakeRootfsStore rootfs;
  final FakeLocalModelStore localModels;
  final FakeLocalRuntime localRuntime;

  /// What the lifecycle listener would have reported.
  set appHidden(bool hidden) =>
      container.read(appHiddenProvider.notifier).set(hidden);

  /// The warm-up, where a test asked for one — null otherwise.
  final LocalPrefill? prefill;

  final FakeBackgroundWork work;
  final ProviderContainer container;

  ChatRepository get repo => container.read(chatRepositoryProvider);

  /// The sidebar's data, as the shell hands it to the view.
  SidebarData get sidebarData => container.read(sidebarDataProvider);

  /// This device's settings documents as they stand on disk, read the way the
  /// app reads them rather than off the notifier's state.
  SettingsRepo get stored => SettingsRepo(container.read(appDataProvider));

  AppSettings get storedSettings => stored.appAt(SettingsOrigin.here);

  ProjectSettings storedProjectSettings(String? project) =>
      stored.projectAt(SettingsOrigin.here, project: project);

  /// Loads [modelId] the way a turn would, under the default settings.
  Future<LocalInstance> serveLocal(
    String modelId, {
    String? device,
    int maxRunning = 1,
  }) => container
      .read(localEngineProvider)
      .serve(modelId, testLocalOptions(device: device, maxRunning: maxRunning));

  /// Settings on disk, written the way the app writes them. Anything already
  /// holding the old ones has to read again: the notifier is how the app would
  /// tell them, and this goes behind its back.
  Future<void> seedSettings(AppSettings settings) async {
    await _landed(
      stored.writeAll(settings.doc, SettingAddress.app(SettingsOrigin.here)),
    );
    container.invalidate(appSettingsProvider);
  }

  /// [project]'s settings on disk (null: the default project's), as
  /// [seedSettings] writes the app's.
  Future<void> seedProjectSettings(
    ProjectSettings settings, {
    String? project,
  }) async {
    await _landed(
      stored.writeAll(
        settings.doc,
        SettingAddress.project(SettingsOrigin.here, project: project),
      ),
    );
    container.invalidate(projectSettingsProvider(project));
  }

  /// [values] in paired device [deviceId]'s app settings, or [project]'s where
  /// given, as the replica this device keeps of them holds them.
  Future<void> seedDeviceSettings(
    String deviceId,
    Map<Setting, Object?> values, {
    String? project,
  }) {
    final origin = SettingsOrigin.device(deviceId);
    return container
        .read(appDataProvider)
        .update(
          project == null
              ? SettingAddress.app(origin)
              : SettingAddress.project(origin, project: project),
          change: (doc) => doc.setAll(values),
        );
  }

  /// Each paired device's projects listed apart from this device's rather than
  /// folded in by name.
  Future<void> listDevicesApart() =>
      seedSettings(AppSettings(combinedProjectView: false));

  Future<void> seedProviders(List<LlmProviderConfig> providers) =>
      seedSettings(AppSettings(llmProviders: providers));

  /// Pick both of [voiceModelPair], which is what makes voice mode ready; from
  /// a `testWidgets` body this wants a real clock.
  Future<void> pickVoiceModels() async {
    final settings = container.read(appSettingsProvider.notifier);
    await settings.setVoiceModel(
      voiceRecognitionSlot,
      onDevice(voiceModelPair.recognition),
    );
    await settings.setVoiceModel(
      voiceSpeechSlot,
      onDevice(voiceModelPair.speech),
    );
  }

  Future<Chat> seedChat({String title = "old chat", String? project}) =>
      repo.createChat(title: title, project: project);

  /// A chat open to be taken away from: nothing selected is the new-chat
  /// screen.
  Future<Chat> openSomeChat({String title = "old chat"}) async {
    final chat = await seedChat(title: title);
    container.read(selectedChatIdProvider.notifier).select(chat.state.id);
    return chat;
  }

  Future<void> writeChat(Chat chat, {bool finished = true}) =>
      writeChatVia(repo, chat, finished: finished);

  /// The chat's settings as this device's document holds them, written
  /// behind the app's back as [seedSettings] does.
  Future<void> seedChatMeta(String chatId, ChatMeta meta) async {
    final at = SettingAddress.chat(
      SettingsOrigin.here,
      chatId,
      project: await repo.projectOf(chatId),
    );
    await _landed(stored.writeAll(meta.doc, at));
  }

  /// A seeded chat made temporary at the chat level; `reanchor` is
  /// load-bearing, since without it the TTL has nothing to count from and the
  /// chat is silently not temporary.
  Future<void> makeTemporary(
    ChatState state, {
    TempChatTtl ttl = TempChatTtl.hours24,
  }) async {
    await seedChatMeta(state.id, ChatMeta(tempChatTtl: ttl));
    await repo.saveState(state, reanchor: true);
  }

  Future<ChatMeta> savedMeta(String chatId) => repo.loadMeta(chatId);

  /// Pump [child] as the whole app; [settle] false is for a widget that never
  /// comes to rest. Wraps in `FocusFollowsKeyboard` and the app's own palette,
  /// as `main` does.
  Future<void> pump(
    WidgetTester tester,
    Widget child, {
    bool settle = true,
    Brightness brightness = Brightness.light,
  }) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          // A plain ripple rather than Material 3's InkSparkle, which a test
          // host paints as a fragment shader the CPU rasterizes.
          theme: entoliTheme(
            brightness,
          ).copyWith(splashFactory: InkRipple.splashFactory),
          onGenerateRoute: appRoute,
          // As `main` attaches it: what closes the pages over the
          // conversation counts them by it.
          navigatorObservers: [container.read(appRoutesProvider)],
          builder: (context, app) =>
              DecorativeMotion(enabled: false, child: app!),
          home: FocusFollowsKeyboard(child: child),
        ),
      ),
    );
    if (settle) await settleIo(tester);
  }

  /// A finished reply holding [markdown]: a streaming one shows raw text.
  Future<void> pumpReply(
    WidgetTester tester,
    String markdown, {
    Brightness brightness = Brightness.light,
  }) => pump(
    tester,
    Scaffold(
      body: MessageBubble(
        chatId: "chat-1",
        message: Message(
          id: "m1",
          role: MessageRole.assistant,
          createdAt: DateTime(2026),
          parts: [TextPart(text: markdown)],
        ),
      ),
    ),
    brightness: brightness,
  );

  /// `tempConfig` already registers the directory's own teardown.
  void dispose() {
    prefill?.dispose();
    container.dispose();
    ModelCatalog.notifier.value = ModelCatalog.empty;
    GrokProvider.platformSecrets = null;
  }
}

/// A real [SyncHub] with nothing under it: an in-memory registry and secret
/// store, and no signaling, so it binds no socket and dials nothing.
Future<SyncHub> testSyncHub({
  DeviceRegistry? devices,
  AppSettings Function()? settings,
  String? hostname,
  RelayDial? relayDial,
  CloudBoard? cloudBoard,
  PeerLinkFactory? createLink,
}) async {
  final identity = await SyncIdentity.load(FakeSecretStore());
  return SyncHub(
    identity: identity,
    crypto: await testCrypto(identity),
    registry: devices ?? FakeDeviceRegistry(),
    settings: settings ?? AppSettings.new,
    lanSignaling: () => null,
    // The VM has no WebRTC engine, so a route that gets as far as a peer
    // connection fails here the way it would without the plugin.
    createLink:
        createLink ??
        ({required iceServers}) =>
            throw UnsupportedError("no peer connection under test"),
    hostname: hostname,
    // Nothing to dial by default, so a test that forgets one fails rather
    // than reaching the network from whatever URL it configured.
    relayDial: relayDial ?? FakeRelaySignaling().dial,
    cloudBoard: cloudBoard,
    settingsLedger: FileSettingsLedger(MemoryFileSystem(), "/sync/settings"),
  );
}

/// Put a whole chat on disk as its state, then the records a turn would have
/// appended; there is no whole-log write instead — see `ChatStore.append`.
Future<void> writeChatTo(
  ChatStore store,
  Chat chat, {
  bool finished = true,
}) async {
  await store.saveState(chat.state);
  await store.append(chat.state.id, _asWritten(chat.messages, finished));
}

/// The same through a [ChatRepository], which resolves the TTL and anchors it.
Future<void> writeChatVia(
  ChatRepository repo,
  Chat chat, {
  bool finished = true,
}) async {
  await repo.saveState(chat.state);
  await repo.append(chat.state.id, _asWritten(chat.messages, finished));
}

/// The records, plus the one closing each reply: a log with no closing record
/// reads as a turn the process was killed in the middle of, which is the point
/// of `finished: false`. Stamped the way the room writes every message: a
/// reply that names no author is Athena's, and a say that names no one was
/// said to her.
List<ChatRecord> _asWritten(List<Message> messages, bool finished) => [
  ...recordsOf([
    for (final m in messages)
      switch (m.role) {
        MessageRole.assistant when m.author == null => m.copyWith(
          author: "@athena",
        ),
        MessageRole.user when m.addressees.isEmpty => m.copyWith(
          addressees: const ["@athena"],
        ),
        _ => m,
      },
  ]),
  if (finished)
    for (final m in messages.where((m) => m.role == MessageRole.assistant))
      ChatRecord.turnEnd(
        messageId: m.id,
        reason: TurnEnd.done,
        context: m.context,
      ),
];

/// A chat's state as a store test hands it in, dated so [day] orders one
/// against another.
ChatState makeState(String id, {String? project, int day = 2}) => ChatState(
  id: id,
  title: "Test chat $id",
  createdAt: DateTime.utc(2026, 1, 1),
  updatedAt: DateTime.utc(2026, 1, day),
  project: project,
);

/// Settle, giving the app's own file I/O real time as it goes: rounds until
/// the disk owes no answer and nothing animates. [least] rounds happen whatever
/// the disk says, for what is real work and not a file; past [tries], a round
/// still follows while something animates, up to [limit], after which a disk
/// that has not answered fails the test.
Future<void> settleIo(
  WidgetTester tester, {
  int least = 6,
  int tries = 40,
  Duration limit = const Duration(seconds: 20),
}) async {
  final end = DateTime.now().add(limit);
  var rounds = 0;
  do {
    var quiet = false;
    while (rounds < least ||
        !quiet ||
        (tester.binding.transientCallbackCount > 0 &&
            (rounds < tries || DateTime.now().isBefore(end)))) {
      if (!quiet && rounds >= least && DateTime.now().isAfter(end)) {
        fail("the disk never came to rest");
      }
      quiet = await _round(tester);
      rounds++;
    }
    await tester.pumpAndSettle();
  } while (TrackedDisk.busy);
}

/// Real time for what is in flight to land, then a frame to read it in; true
/// where the disk owed nothing on either side.
Future<bool> _round(WidgetTester tester) async {
  final before = TrackedDisk.busy;
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 5)),
  );
  await tester.pump(const Duration(milliseconds: 16));
  return !before && !TrackedDisk.busy;
}

/// [settleIo]'s rounds without the settle, for a page holding something that
/// never comes to rest: until [n] rounds in a row in which the disk owed
/// nothing.
Future<void> frames(WidgetTester tester, [int n = 20]) async {
  var still = 0;
  while (still < n) {
    still = await _round(tester) ? still + 1 : 0;
  }
}

/// Pump until [done] holds, letting real file I/O run between frames, then
/// settle; bound by real time and fails rather than returning. For a tap whose
/// effect lands on disk: [settleIo]'s rounds are a guess at how long the I/O
/// takes, and a loaded CI machine outlasts them.
Future<void> settleUntil(
  WidgetTester tester,
  bool Function() done, {
  String what = "it",
  Duration limit = const Duration(seconds: 15),
}) async {
  final end = DateTime.now().add(limit);
  while (!done()) {
    if (DateTime.now().isAfter(end)) fail("$what never happened");
    await _round(tester);
  }
  await tester.pumpAndSettle();
}

/// Pump until [work] completes, letting real file I/O run in between; for a
/// future made on the fake clock, which [io] must not await even once it has
/// finished, since it answers through the clock's microtasks and nothing pumps
/// inside `runAsync`.
Future<T> settleOn<T>(
  WidgetTester tester,
  Future<T> work, {
  String what = "it",
}) async {
  var done = false;
  work.then((_) => done = true, onError: (_) => done = true);
  await settleUntil(tester, () => done, what: what);
  return work;
}

/// Run [body] where its file I/O can actually complete: a `testWidgets` body
/// runs on a fake clock, and awaiting a save directly in one waits forever.
/// Work already started on the fake clock is [settleOn]'s.
Future<T> io<T>(WidgetTester tester, Future<T> Function() body) async {
  // Drain first: the store runs one operation at a time, so a read here would
  // queue behind a save the turn left in flight, and that save only advances
  // when the tree is pumped, which cannot happen inside `runAsync`.
  await settleIo(tester);
  return (await tester.runAsync(body)) as T;
}

/// Type [text] into the composer and send it, then wait for the bubble. The
/// bare `pump` is required, since the send button is dead until the frame
/// after the field has something in it; the wait is for the bubble, not [text],
/// which is still in the field, and not `settleIo`, which would stop while the
/// chat was being written.
Future<void> sendMessage(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(TextField).last, text);
  await tester.pump();
  await tester.tap(find.byIcon(Icons.send));
  await pumpUntil(tester, find.byType(MessageBubble));
  await settleIo(tester);
}

/// Pump until [until] matches, letting real file I/O run in between; fails
/// where nothing ever does.
Future<void> pumpUntil(
  WidgetTester tester,
  Finder until, {
  Duration limit = const Duration(seconds: 15),
}) async {
  final end = DateTime.now().add(limit);
  while (until.evaluate().isEmpty) {
    if (DateTime.now().isAfter(end)) {
      fail("never found ${until.describeMatch(Plurality.one)}");
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump();
  }
}

/// A chat parked mid-turn with [event] delivered and [until] on screen; the
/// turn is held open, so the composer is gone and answering is the only way on.
/// Returns the chat's id.
Future<String> heldTurn(
  WidgetTester tester,
  TestApp app, {
  required AgentEvent event,
  required Finder until,
  String prompt = "get on with it",
  EdgeInsets bars = EdgeInsets.zero,
}) async {
  app.backend.scriptedEvents = [event];
  app.backend.hold = Completer<void>();
  addTearDown(() => app.backend.hold?.complete());

  final chat = await io(tester, () => app.repo.createChat());
  final id = chat.state.id;
  app.container.read(selectedChatIdProvider.notifier).select(id);
  await app.pump(
    tester,
    underSystemBars(bars, const ChatPage()),
    settle: false,
  );
  await pumpUntil(tester, find.byType(Composer));
  await io(tester, () => app.container.read(hostedChatOf(id)).send(prompt));
  await pumpUntil(tester, until);
  return id;
}

/// [row] drawn alone in the narrowest host one asks for: a scope and a
/// scaffold, with [handOff] bound for a row whose press asks for one.
Future<void> pumpTranscriptRow(
  WidgetTester tester,
  TranscriptRow row, {
  TranscriptHandOff? handOff,
}) => tester.pumpWidget(
  ProviderScope(
    overrides: [
      if (handOff != null)
        transcriptHandOffProvider.overrideWithValue((_) => handOff),
    ],
    child: MaterialApp(
      home: Scaffold(
        body: TranscriptRowView(row, message: (_) => const SizedBox.shrink()),
      ),
    ),
  ),
);

/// Android's back key: true if something in the app handled it. Asks the
/// framework directly; [frameworkHandlesBack] is the half a real press needs.
Future<bool> pressBack(WidgetTester tester) async {
  final handled = await tester.binding.handlePopRoute();
  await settleIo(tester);
  return handled;
}

/// Out of the providers editor to the page under it, where it is open.
Future<void> leaveProvidersEditor(WidgetTester tester) async {
  if (find.byType(ProvidersEditorPage).evaluate().isNotEmpty) {
    await pressBack(tester);
  }
  expect(find.byType(ProvidersEditorPage), findsNothing);
}

/// Every answer the framework has given the platform about who owns the back
/// key, newest last; Android keeps its own back callback disabled while the
/// latest is false. Install it before the thing under test. It resumes the app
/// too, since a test starts with no lifecycle state, and takes
/// `SystemChannels.platform` over.
List<bool> frameworkHandlesBack(WidgetTester tester) {
  final answers = <bool>[];
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == "SystemNavigator.setFrameworkHandlesBack") {
      answers.add(call.arguments as bool);
    }
    return null;
  });
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );
  messenger.handlePlatformMessage(
    "flutter/lifecycle",
    const StringCodec().encodeMessage(AppLifecycleState.resumed.toString()),
    (_) {},
  );
  return answers;
}

/// Everything the app put on the clipboard, in order; takes
/// `SystemChannels.platform` over the way [frameworkHandlesBack] does.
List<String> clipboard(WidgetTester tester, {List<String>? html}) {
  final copied = <String>[];
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == "Clipboard.setData") {
      copied.add((call.arguments as Map)["text"] as String);
    }
    return null;
  });
  // The rich copy's channel, its text half read as any other copy's. Unmocked
  // it would answer in real time, after the test has stopped pumping.
  const rich = MethodChannel("agent_chat/clipboard");
  messenger.setMockMethodCallHandler(rich, (call) async {
    if (call.method == "setHtml") {
      final arguments = call.arguments as Map;
      copied.add(arguments["plain"] as String);
      html?.add(arguments["html"] as String);
    }
    return null;
  });
  addTearDown(() {
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    messenger.setMockMethodCallHandler(rich, null);
  });
  return copied;
}

/// A mouse drag from [from] to [to] ([to] null collapses the selection at
/// [from]) and Ctrl+C over it, settled in real rounds since a formula is drawn
/// to a picture first.
Future<void> dragCopy(WidgetTester tester, Offset from, {Offset? to}) async {
  final gesture = await tester.startGesture(
    from,
    kind: PointerDeviceKind.mouse,
  );
  await tester.pump();
  if (to != null) await gesture.moveTo(to);
  await tester.pump();
  await gesture.up();
  await tester.pumpAndSettle();
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await settleIo(tester);
}

/// The soft keyboard, the way the platform reports one: insets over the bottom
/// of the window; [up] false is it going away, which on Android is all a back
/// gesture says about it.
Future<void> softKeyboard(WidgetTester tester, {required bool up}) async {
  addTearDown(tester.view.resetViewInsets);
  tester.view.viewInsets = FakeViewPadding(bottom: up ? 300 : 0);
  await tester.pump();
}

/// The two models a ready voice session needs, installed through
/// `TestApp.create(voiceModels: ...)` and picked through
/// [TestApp.pickVoiceModels]; a copy that installs one id and picks another
/// leaves voice mode not ready.
const voiceModelPair = (recognition: "whisper-tiny", speech: "piper-en_US-amy");

/// The same pair as a set, which is the shape `TestApp.create` installs.
final voiceModelIds = {voiceModelPair.recognition, voiceModelPair.speech};

/// What About reads: nothing serves `version.json` under `flutter test`, see
/// `appVersion` in `core/platform/`.
const testAppVersion = "1.2.3";

/// Whether [button] would do anything if pressed: a dead one is still hit by a
/// tap, so its callback is the only thing that says so.
bool enabled(WidgetTester tester, Finder button) =>
    switch (tester.widget(button)) {
      IconButton(:final onPressed) => onPressed != null,
      ButtonStyleButton(:final onPressed) => onPressed != null,
      final other => throw ArgumentError("not a button: ${other.runtimeType}"),
    };

Finder buttonTipped(String tooltip) => find.ancestor(
  of: find.byTooltip(tooltip),
  matching: find.byType(IconButton),
);

/// Whether [field] holds the caret, asked of the `EditableText` inside it: a
/// `TextField` here has no `FocusNode` of its own.
bool holdsCaret(WidgetTester tester, Finder field) => tester
    .widget<EditableText>(
      find.descendant(of: field, matching: find.byType(EditableText)),
    )
    .focusNode
    .hasFocus;

/// Run the test in a window of [size], put back when it ends.
void useWindow(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

/// The app under system bars, the way Android draws it.
Widget underSystemBars(EdgeInsets padding, Widget child) => Builder(
  builder: (context) => MediaQuery(
    data: MediaQuery.of(
      context,
    ).copyWith(padding: padding, viewPadding: padding),
    child: child,
  ),
);

/// Bring [target] into view, since a page taller than the window builds only
/// what shows.
Future<void> scrollTo(WidgetTester tester, Finder target) async {
  if (target.evaluate().isEmpty) {
    await tester.dragUntilVisible(
      target,
      find.byType(Scrollable).first,
      const Offset(0, -120),
    );
    await tester.pumpAndSettle();
  }
  // Built is not the same as tappable: the drag stops as soon as the target
  // exists.
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
}

Future<void> pumpProjectPrompts(
  WidgetTester tester,
  TestApp app,
  CompletionKind kind,
  String? project,
) async {
  await app.pump(
    tester,
    ProjectPromptsPage(kind: kind, at: ProjectAddress(project)),
  );
  await settleIo(tester);
}

/// The settings page opened on [category], named at every call site since there
/// is no default.
Future<void> pumpSettings(
  WidgetTester tester,
  TestApp app,
  SettingsCategory category,
) async {
  await app.pump(tester, const SettingsPage());
  await openCategory(tester, category);
}

Finder tile(String label) => find.widgetWithText(ListTile, label);

/// The settings page at its Appearance section, which sits far enough down the
/// General page to need scrolling to.
Future<void> pumpAppearance(WidgetTester tester, TestApp app) async {
  await pumpSettings(tester, app, SettingsCategory.general);
  await scrollTo(tester, find.text("Appearance"));
}

/// Move the settings page to [category]: wide, the categories are a panel;
/// narrow, they are the page and each category is pushed over it.
Future<void> openCategory(
  WidgetTester tester,
  SettingsCategory category,
) async {
  if (find.widgetWithText(AppBar, "Settings").evaluate().isEmpty) {
    await pressBack(tester);
  }
  final categoryTile = tile(category.label.english);
  // Coming back from a far-down category, the one wanted can be above the
  // viewport, where [scrollTo]'s drag-up cannot find it.
  if (categoryTile.evaluate().isEmpty) {
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 400));
    await tester.pumpAndSettle();
  }
  // The drag-down runs first: [scrollTo]'s drag-up would otherwise align the
  // list so far up that the categories above fall out of the tree.
  await scrollTo(tester, categoryTile);
  await tester.tap(categoryTile);
  await settleIo(tester);
}

Finder settingSwitch(String title) =>
    find.widgetWithText(ResettableSwitch, title);

Switch switchOn(WidgetTester tester, Finder row) => tester.widget<Switch>(
  find.descendant(of: row, matching: find.byType(Switch)),
);

/// Open the model dropdown under the field labelled [label], defaulting to the
/// one under "LLM".
Future<void> openPickerFor(WidgetTester tester, {String label = "LLM"}) async {
  final labelField = find.ancestor(
    of: find.text(label),
    matching: find.byType(LabelledField),
  );
  await openModelCatalog(
    tester,
    field: find.descendant(of: labelField, matching: find.byType(ModelPicker)),
  );
}

/// Open the catalog of the [ModelPicker] [field] finds, or the only one.
Future<void> openModelCatalog(WidgetTester tester, {Finder? field}) async {
  await tester.tap(
    find.descendant(
      of: field ?? find.byType(ModelPicker),
      matching: find.byType(InputDecorator),
    ),
  );
  await tester.pumpAndSettle();
}

/// Open a picker's catalog and pick the entry reading [label]: a model by
/// its `<provider> · <id>` line, a quick pick by its title.
Future<void> pickModel(
  WidgetTester tester,
  String label, {
  Finder? field,
}) async {
  await openModelCatalog(tester, field: field);
  await tester.dragUntilVisible(
    find.text(label),
    find.byType(CustomScrollView),
    const Offset(0, -200),
  );
  await tester.tap(find.text(label).last);
  await settleIo(tester);
}

/// The model cards and quick picks of an open catalog, top to bottom: each
/// quick pick's title and each card's `<provider> · <id>` line.
List<String> catalogLabels(WidgetTester tester) => [
  for (final t in tester.widgetList<Text>(
    find.descendant(
      of: find.byType(CustomScrollView),
      matching: find.byType(Text),
    ),
  ))
    ?t.data,
];

/// Item labels of the open dropdown popup, which renders in its own ListView
/// above the page's.
List<String?> popupLabels(WidgetTester tester) => tester
    .widgetList<Text>(
      find.descendant(
        of: find.byType(ListView).last,
        matching: find.byType(Text),
      ),
    )
    .map((t) => t.data)
    .toList();

/// Give whatever is still in flight a chance to land; the predicate may be
/// async. For `test`, not `testWidgets`, since it waits on the real clock.
Future<void> waitFor(
  FutureOr<bool> Function() done, {
  String what = "it",
  Duration limit = const Duration(seconds: 15),
}) async {
  final end = DateTime.now().add(limit);
  while (!await done()) {
    if (DateTime.now().isAfter(end)) fail("$what never happened");
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
}

/// Whether [a] and [b] hold the same synced items, a null field being no
/// field.
bool sameSyncedItems(SyncedItems a, SyncedItems b) =>
    const DeepCollectionEquality().equals(_filled(a), _filled(b));

SyncedItems _filled(SyncedItems items) => {
  for (final MapEntry(:key, :value) in items.entries)
    key: {
      for (final field in value.entries)
        if (field.value != null) field.key: field.value,
    },
};

/// A store whose next look at a chat can be held up.
mixin HeldStateReads on ChatStore {
  final _reads = NextHold();

  /// Holds the next one until what this returns is called, or the test ends.
  void Function() holdNext() => _reads.arm();

  @override
  Future<ChatState?> loadState(String id) async {
    await _reads.take();
    return super.loadState(id);
  }
}

/// A hold on the next call of something a fake store does.
class NextHold {
  Completer<void>? _held;

  /// Holds the next call until what this returns is called, or the test ends.
  void Function() arm() {
    final held = _held = Completer();
    void release() {
      if (!held.isCompleted) held.complete();
    }

    addTearDown(release);
    return release;
  }

  /// What the call now being made waits on, null where it is not held; the
  /// hold is spent either way.
  Future<void>? take() {
    final held = _held;
    _held = null;
    return held?.future;
  }
}

/// A data directory that cleans itself up when the test ends, with the default
/// project's directories made.
AppConfig tempConfig([String prefix = "agent_chat_test_"]) {
  final tmp = Directory.systemTemp.createTempSync(prefix);
  final disk = TrackedDisk();
  final config = AppConfig.forDirectory(disk, tmp.path);
  Directory(config.chatsDir()).createSync(recursive: true);
  Directory(config.projectWorkspaceDir()).createSync(recursive: true);
  addTearDown(() async {
    await disk.retire();
    if (!tmp.existsSync()) return;
    // The read-only guard leaves the skills directories `555`; a deletion
    // needs the parent writable, so give it back. Windows does not need this.
    if (!Platform.isWindows) {
      try {
        Process.runSync("chmod", ["-R", "u+w", tmp.path]);
      } catch (_) {}
    }
    tmp.deleteSync(recursive: true);
  });
  return config;
}

/// A data directory in memory, for a test the disk is incidental to.
AppConfig memoryConfig() {
  final config = AppConfig.forDirectory(MemoryFileSystem(), "/data");
  config.fs.directory(config.chatsDir()).createSync(recursive: true);
  config.fs.directory(config.projectWorkspaceDir()).createSync(recursive: true);
  return config;
}

/// An empty temp directory, torn down when the test ends, for a file staged
/// outside any data directory.
Directory tempDir([String prefix = "agent_chat_test_"]) {
  final dir = Directory.systemTemp.createTempSync(prefix);
  addTearDown(() => dir.deleteSync(recursive: true));
  return dir;
}

/// A data directory [AppConfig.load] made from nothing, the state a first
/// launch is in.
Future<AppConfig> loadedTempConfig() =>
    AppConfig.load(const LocalFileSystem(), tempDir().path);

/// [config]'s settings store, for a test with no app around to hold the one
/// [TestApp.stored] is.
SettingsRepo settingsIn(AppConfig config) => SettingsRepo(AppData(config));

/// [values] set in this device's app settings, or [project]'s where given
/// (the default project's where [defaultProject]); a refusal throws, as in
/// [TestApp.seedSettings].
Future<void> seedHere(
  AppConfig config,
  Map<Setting, Object?> values, {
  String? project,
  bool defaultProject = false,
}) => _landed(
  settingsIn(config).putAll(values, _hereAt(project, defaultProject)),
);

/// [doc] written over this device's app settings, or [project]'s where given,
/// as [seedHere] writes.
Future<void> seedHereDoc(
  AppConfig config,
  SettingsDocument doc, {
  String? project,
}) => _landed(settingsIn(config).writeAll(doc, _hereAt(project, false)));

SettingAddress _hereAt(String? project, bool defaultProject) =>
    project == null && !defaultProject
    ? const SettingAddress.app(SettingsOrigin.here)
    : SettingAddress.project(SettingsOrigin.here, project: project);

/// A seeding write that did not land would leave the test asserting on the
/// wrong state.
Future<void> _landed(Future<String?> write) async {
  if (await write case final refused?) throw StateError(refused);
}

/// [data] holding [settings] as this device's app settings, in memory only:
/// a write to the settings file through another store replaces them.
AppData withAppSettings(AppData data, AppSettings settings) {
  data
      .document(const SettingAddress.app(SettingsOrigin.here))
      .restore(settings.doc);
  return data;
}

/// A repository over [config]'s chats, holding [settings] as
/// [withAppSettings] does.
ChatRepository repoOver(
  AppConfig config,
  AgentBackend backend,
  AppSettings settings,
) => ChatRepository(
  FileChatStore(config),
  backend,
  withAppSettings(AppData(config), settings),
);

/// The chat's meta file as written, not as the repository resolves it.
ChatMeta metaOnDisk(AppConfig config, String chatId) => ChatMeta.fromJson(
  jsonDecode(config.fs.file(config.metaFile(chatId)).readAsStringSync())
      as Map<String, dynamic>,
);

/// Where a paired device's replica is filed: the folder itself, or [rest] under
/// it.
String replicaFile(
  AppConfig config,
  String device, [
  List<String> rest = const [],
]) => p.joinAll([config.syncDir, device, ...rest]);

/// Reload a project's prompt library and settle, since the reload is real file
/// I/O; [settle] false leaves the page pumping.
Future<void> reloadLibrary(
  WidgetTester tester,
  TestApp app, {
  String? project,
  bool settle = true,
}) async {
  await tester.runAsync(
    () => app.container.read(promptLibraryProvider(project).notifier).reload(),
  );
  if (settle) await settleIo(tester);
}

/// Write a skill the library will offer: one folder, one `SKILL.md` with
/// conforming frontmatter, the folder name being the skill's name.
Future<void> writeSkill(
  TestApp app,
  String name, {
  String? project,
  Map<String, String> metadata = const {},
}) async {
  final file = File(
    "${app.config.promptsDir(CompletionKind.skill, project: project)}/$name/SKILL.md",
  );
  await file.create(recursive: true);
  final metadataBlock = metadata.isEmpty
      ? ""
      : "\nmetadata:\n"
            "${[for (final e in metadata.entries) "  ${e.key}: \"${e.value}\""].join("\n")}\n";
  await file.writeAsString(
    "---\nname: $name\ndescription: do $name$metadataBlock\n---\n\nDo $name.\n",
  );
}

/// The preview of the [PromptField] labelled [label], which opens its page.
Finder promptPreview(String label) => find.descendant(
  of: find.byWidgetPredicate((w) => w is PromptField && w.label == label),
  matching: find.byType(InkWell),
);

/// The text of the open [PromptEditor], anchored to it: a route under another
/// is still in the tree.
CodeLineEditingController promptEditorText(WidgetTester tester) => tester
    .widget<CodeEditor>(
      find.descendant(
        of: find.byType(PromptEditor),
        matching: find.byType(CodeEditor),
      ),
    )
    .controller!;

/// [text] typed into the open [PromptEditor], the caret left after it.
void typeInPrompt(WidgetTester tester, String text) {
  final editor = promptEditorText(tester)..text = text;
  final last = editor.codeLines.length - 1;
  editor.selection = CodeLineSelection.collapsed(
    index: last,
    offset: editor.codeLines[last].text.length,
  );
}

/// Write [text] into the [PromptField] labelled [label], through the editor
/// it opens.
Future<void> writePrompt(
  WidgetTester tester,
  String text, {
  String label = "Prompt",
}) async {
  final edit = promptPreview(label);
  await scrollTo(tester, edit);
  await tester.tap(edit);
  await settleIo(tester);
  typeInPrompt(tester, text);
  await tester.pump();
  await tester.tap(
    find.descendant(
      of: find.byType(PromptEditor),
      matching: find.byTooltip("Save"),
    ),
  );
  await settleIo(tester);
}

/// Find in the open chat, from the title bar's magnifier or, where the bar is
/// too narrow for it, from the bar's menu. [settle] is off for a chat holding a
/// turn, whose spinner never lets a settle finish.
Future<void> openFind(WidgetTester tester, {bool settle = true}) async {
  final button = find.byTooltip("Find in conversation");
  if (button.evaluate().isNotEmpty) {
    await tester.tap(button);
  } else {
    await tester.tap(find.byTooltip("More"));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text("Find in conversation"));
  }
  await tester.pump();
  await tester.pump();
  if (settle) {
    await settleIo(tester);
  } else {
    await frames(tester);
  }
}

/// An on-device voice model, by its catalog id, as a pick.
ModelChoice onDevice(String id) => (providerId: localProviderId, modelId: id);
