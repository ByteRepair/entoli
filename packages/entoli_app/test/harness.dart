import "dart:async";
import "dart:io";

import "package:file/memory.dart";

import "package:file/local.dart";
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
import "package:http/http.dart" as http;
import "package:entoli_core/agent/integrations/device_integrations.dart";
import "package:entoli_core/agent/integrations/integration.dart";
import "package:entoli_core/agent/llm/openai_client.dart";
import "package:http/testing.dart" show MockClient;
import "package:entoli_core/model/config.dart";
import "package:entoli_app/data/local/local_instance.dart";
import "package:entoli_app/data/local/local_prefill.dart";
import "package:entoli_shell/entoli_shell.dart";
import "package:entoli_core/store/file_chat_store.dart";
import "package:entoli_app/data/local/llama_engine.dart";
import "package:entoli_app/data/local/local_engine.dart";
import "package:entoli_app/data/local/byte_repair_store.dart";
import "package:entoli_app/data/sync/peers.dart" show PeerState, PeerStatus;
import "package:entoli_app/data/sync/sync_hub.dart"
    show FileSettingsLedger, RemoteChatEntry, RemoteProject, SyncHub;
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
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/app_update.dart";
import "package:entoli_core/model/builtin_project.dart";
import "package:entoli_app/ui/widgets/prompt_field.dart";
import "package:entoli_core/model/chat_log.dart";
import "package:entoli_core/model/chat_meta.dart";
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
import "package:entoli_core/model/project.dart" show ProjectRef;
import "package:entoli_app/data/builtin/llm/providers/presets.dart"
    show CliProvider;
import "package:entoli_app/data/local/apple_fm.dart" show AppleFm;
import "package:entoli_app/providers.dart";
import "package:entoli_app/app/chat_controller.dart";
import "package:entoli_app/app/voice_controller.dart";
import "package:entoli_app/app/l10n/language.dart";
import "package:entoli_app/ui/chat/chat_page.dart";
import "package:entoli_app/app/mirror_controller.dart";
import "package:entoli_app/ui/chat/widgets/composer.dart";
import "package:entoli_core/view/chat/widgets/message_bubble.dart";
import "package:entoli_app/ui/focus_follows_keyboard.dart";
import "package:entoli_app/ui/settings/settings_page.dart";
import "package:entoli_app/ui/selection.dart";
import "package:entoli_core/view/theme.dart";
import "package:entoli_core/view/widgets/decorative_motion.dart";
import "package:entoli_app/ui/settings/settings_category.dart";
import "package:entoli_core/model/rootfs.dart";

import "fake_talker.dart";
import "fakes.dart";
import "live_service.dart";
import "tracked_disk.dart";

/// The shell a test gets by default: a real host shell where the test pretends
/// to be a phone — any [LinuxHost] but a desktop's — and `UnavailableShell`
/// otherwise. The terminal settings page gates on `canRunCommands`, so a test
/// pretending to be a phone has to answer true the way the real one would. A
/// test pretending to be a native desktop passes [shell] explicitly.
Shell _defaultShell(LinuxHost linux) => linux.hasHostShell
    ? const UnavailableShell()
    : LocalShell(environment: () => const {});

/// The fixed "now" every test runs under, so a reminder's fire time is judged
/// against this rather than the wall clock. Picked before every reminder fire
/// date the suite uses, so a trigger due "today" stays due and one set for
/// later is not yet due.
final _testNow = DateTime(2026, 7, 1, 12);

/// The app over a throwaway data directory, with the backend faked. Create one
/// per test and [dispose] it in `tearDown`.
/// The wait before a turn's retry round, which a test sets rather than waits
/// out: the real backoff until it does.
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
    required this.liveVoice,
    required this.voiceModels,
    required this.rootfs,
    required this.localModels,
    required this.localRuntime,
    required this.prefill,
    required this.work,
    required this.subAgents,
    required this.container,
  });

  /// The secrets the app's notifier writes into — exposed so a test can assert
  /// on what a settings save put in the store, the way `config` is for the
  /// settings file.
  final AppSecrets secrets;

  /// [store] defaults to the real one over a temp directory, since most of the
  /// suite is checking what the app does with what is on disk. Pass a
  /// [FakeChatStore] where the subject is which records a turn wrote.
  ///
  /// [handoff] is which of the three platforms the workspace explorer thinks it
  /// is on. The default can do nothing outside the app, which is right for
  /// every test that is not about the explorer.
  /// [voiceModels] is which voice models the app has downloaded. The default
  /// has none, which is what takes voice mode off the composer.
  ///
  /// [nativeVoice] is which of the device's own engines it has, the thing an
  /// Android phone answers and nothing else does. It joins [voiceModels] in the
  /// usable set the way `main` builds it, so a test says which engines exist
  /// rather than which sentinel ids to pretend are installed — the ids come
  /// from the fake voice's own `nativePicks`, so a fake made an iPhone's
  /// seeds Apple's. The default has
  /// neither, which is every platform a VM test would otherwise be pretending
  /// to be.
  /// [localModels] is which on-device models are downloaded, and
  /// [localRuntime] what would run one — the two halves the On-device page
  /// turns on. The default has no engine, which is every platform but those
  /// that run models and so what most of the suite should be pretending to be;
  /// [localEngineMissing] is a build that should have carried one and did not.
  /// [linuxes] is which distributions are installed, and [linuxHost] how this
  /// device would run one — the two halves the Terminal page turns on. The
  /// default is a desktop's, which runs none, and so what most of the suite
  /// should be pretending to be.
  /// [byteRepairInstallDir] is the install destination the store is built
  /// with: the guest's `/usr/local/bin` by default, the Android and iOS
  /// answer, which is the one the gate excludes from every host read. A host
  /// path — a desktop's — gates on that instead; null is a desktop with no
  /// install destination. [byteRepairBrewPaths] is where the store looks for
  /// `brew` on a mac target: none by default, so no test reads the machine's
  /// own Homebrew.
  /// [hub] is for the one page that reads a [SyncHub] directly — the Sync
  /// settings category, which draws this device's identity and the paired
  /// list off it. Build one with [testSyncHub], which is asynchronous because
  /// an identity is a generated keypair. Everything else about sync goes
  /// through the provider overrides below and needs no hub at all.
  ///
  /// [remotes] is the Remotes section of the sidebar: chats mirrored from a
  /// paired device. Empty by default, which is every test with no sync in it —
  /// and load-bearing, because it is also what stands in for the [SyncHub]
  /// nothing here builds. [mirrors] is what one of those chats reads as.
  ///
  /// [modelCatalogCached] is whether a models.dev catalog is in hand, so the
  /// setup screen has no catalog to fetch: true by default. [modelsDev]
  /// answers that fetch; by default it fails, so nothing reaches models.dev.
  /// [showAdvanced] draws every advanced setting, as most tests are about
  /// the settings rather than whether they are hidden; null leaves it to the
  /// setting, for the tests of the hiding.
  factory TestApp.create({
    PromptLibrary? library,
    AppUpdateHost updateHost = const UnavailableAppUpdateHost(),
    AppMenus menus = const NoAppMenus(),
    ChatStore? store,
    Shell? shell,
    FakeFileHandoff? handoff,
    Stream<Uri> links = const Stream.empty(),
    FakeVoice? voice,
    FakeLiveVoice? liveVoice,
    FakeReminderAlarms? reminderAlarms,
    List<Trigger> triggers = const [],
    Set<String> voiceModels = const {},
    NativeVoiceEngines nativeVoice = NativeVoiceEngines.none,
    bool assistantGesture = true,
    Set<String> linuxes = const {},
    LinuxHost linuxHost = const NoLinux(),
    Confinement hostConfinement = Confinement.none,
    String? byteRepairInstallDir = guestEsbmcInstallDir,
    List<String> byteRepairBrewPaths = const [],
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
    AppConfig? config,
    List<SetupSource> setupSources = builtInSetupSources,
  }) {
    config ??= tempConfig();
    if (modelCatalogCached) seedCatalog(testProviderModels);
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
    final chats = store ?? FileChatStore(config);
    final linkOpener = FakeLinkOpener();
    final speech = voice ?? FakeVoice();
    final calls = liveVoice ?? FakeLiveVoice();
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
    // The real one over the two fakes it sits between: what a page shows of a
    // warm-up, and what stopping one reaches, is all its own.
    final warmUp = prefill
        ? LocalPrefill(engine: engine, background: work, warmup: testWarmup())
        : null;
    final system = {
      if (nativeVoice.recognition) speech.nativePicks.recognition,
      if (nativeVoice.speech) speech.nativePicks.speech,
    };
    // The real one over an in-memory store: what a settings page reads back
    // after it writes is [AppSecrets]'s own, so faking it would only prove
    // the fake.
    final appSecrets = AppSecrets(FakeSecretStore());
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
      liveVoice: calls,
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
          agentBackendProvider.overrideWithValue(backend),
          retryBackoffProvider.overrideWithValue(retry.call),
          chatSubAgentsProvider.overrideWith(
            (ref, chatId) => subAgents.putIfAbsent(chatId, FakeSubAgents.new),
          ),
          ...appTranscriptOverrides,
          shellProvider.overrideWithValue(shell ?? _defaultShell(linuxHost)),
          appConfigProvider.overrideWithValue(config),
          if (appleFm != null) appleFmProvider.overrideWithValue(appleFm),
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
          liveVoiceProvider.overrideWithValue(calls),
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
          byteRepairStoreProvider.overrideWithValue(
            ByteRepairStore(
              config: config,
              project: ByteRepairProject().dir,
              workspace: config.projectWorkspaceDir(
                project: ByteRepairProject().dir,
              ),
              installDir: byteRepairInstallDir,
              rootfsStore: linux,
              brewPaths: byteRepairBrewPaths,
            ),
          ),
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
          // What the hub would say of the devices [remotes] are from: named
          // as they are there, online as they are, with the projects their
          // chats are in.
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
          mirrorChatControllerProvider.overrideWith2(
            (id) => FakeMirrorChat(id, mirrors),
          ),
          if (hub == null)
            remoteProjectProvider.overrideWith2(
              (project) => FakeRemoteProject(project, remoteProjects),
            ),
        ],
      ),
    );
    // A pick resolves against the providers the gates read, as the app's
    // registry resolves against the same settings and installs.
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
  /// platform but Android and so what most of the suite should be pretending
  /// to be.
  final FakeReminderAlarms reminderAlarms;
  final FakeBackupHandoff backups;
  final FakeAppRestart restart;
  final ChatStore store;
  final FakeLinkOpener linkOpener;
  final FakeVoice voice;

  /// The live calls voice mode placed.
  final FakeLiveVoice liveVoice;
  final FakeVoiceModelStore voiceModels;
  final FakeRootfsStore rootfs;
  final FakeLocalModelStore localModels;
  final FakeLocalRuntime localRuntime;

  /// What the lifecycle listener would have reported.
  set appHidden(bool hidden) =>
      container.read(appHiddenProvider.notifier).set(hidden);

  /// The warm-up, where a test asked for one — null otherwise, which is the
  /// platform most of the suite is pretending to be.
  final LocalPrefill? prefill;

  final FakeBackgroundWork work;
  final ProviderContainer container;

  ChatRepository get repo => container.read(chatRepositoryProvider);

  /// Loads [modelId] the way a turn would, under the default settings but for
  /// [device] and how many may be loaded at once.
  Future<LocalInstance> serveLocal(
    String modelId, {
    String? device,
    int maxRunning = 1,
  }) => container
      .read(localEngineProvider)
      .serve(modelId, testLocalOptions(device: device, maxRunning: maxRunning));

  /// Settings on disk, written the way the app writes them — which is also
  /// what puts them in the synchronous copy `AppSettings.load` reads.
  Future<void> seedSettings(AppSettings settings) => settings.save(config);

  /// Each paired device's projects listed apart from this device's, rather
  /// than folded in by name as the combined project view the app starts in
  /// does. Needs no await: the settings copy reads see is set before the
  /// write.
  Future<void> listDevicesApart() =>
      seedSettings(AppSettings(combinedProjectView: false));

  /// The app-level default, written the way the app writes it.
  Future<void> seedGlobalDefault({String? providerId, String? modelId}) =>
      seedSettings(
        AppSettings(defaultProviderId: providerId, defaultModelId: modelId),
      );

  /// The configured providers, written the way the app writes them.
  Future<void> seedProviders(List<LlmProviderConfig> providers) =>
      seedSettings(AppSettings(llmProviders: providers));

  /// Pick both of [voiceModelPair], which is what makes voice mode ready. From
  /// a `testWidgets` body this wants a real clock: `io(tester, app.pickVoiceModels)`.
  Future<void> pickVoiceModels() async {
    final settings = container.read(appSettingsProvider.notifier);
    await settings.setVoiceRecognitionModel(voiceModelPair.recognition);
    await settings.setVoiceSpeechModel(voiceModelPair.speech);
  }

  /// Pick a speech-to-speech model, which makes voice mode a live call, and the
  /// service it calls.
  Future<LiveService> pickSpeechToSpeechModel() async {
    const provider = LlmProviderConfig(
      id: "live",
      name: "Live",
      api: LlmApi.openai,
      baseUrl: "https://live.example/v1",
    );
    final settings = container.read(appSettingsProvider.notifier);
    await settings.upsertProvider(provider);
    await settings.setVoiceSpeechToSpeech((
      providerId: provider.id,
      modelId: "gpt-realtime",
    ));
    final service = LiveService(liveVoice);
    backend.modelClient = (baseUrl) =>
        OpenAiClient(baseUrl: baseUrl, httpClient: service.client);
    return service;
  }

  /// Pick a chat model to talk between [pickVoiceModels]' pair, which makes
  /// voice mode a live conversation put together from the three, and what
  /// answers for it.
  Future<FakeTalker> pickConversationModel() async {
    const provider = LlmProviderConfig(
      id: "talk",
      name: "Talk",
      api: LlmApi.openai,
      baseUrl: "https://talk.example/v1",
    );
    await pickVoiceModels();
    final settings = container.read(appSettingsProvider.notifier);
    await settings.upsertProvider(provider);
    await settings.setVoiceConversation((
      providerId: provider.id,
      modelId: "talker",
    ));
    final talker = FakeTalker();
    backend.modelClient = (_) => talker;
    return talker;
  }

  /// A chat that is already in the sidebar, which creating one now is.
  Future<Chat> seedChat({String title = "old chat", String? project}) =>
      repo.createChat(title: title, project: project);

  /// A chat open to be taken away from. Nothing selected is the new-chat
  /// screen, so a test about arriving there has to start somewhere else for
  /// the arrival to be visible at all.
  Future<Chat> openSomeChat({String title = "old chat"}) async {
    final chat = await seedChat(title: title);
    container.read(selectedChatIdProvider.notifier).select(chat.state.id);
    return chat;
  }

  /// Voice mode over [chatId] in the chat pane, or on the new-chat screen for
  /// null, held as the app's root holds it.
  Future<VoiceController> startVoice(String? chatId) async {
    container.listen(voiceControllerProvider, (_, _) {});
    container.read(selectedChatIdProvider.notifier).select(chatId);
    if (chatId != null) {
      await waitFor(
        () => container.read(chatControllerProvider(chatId)).chat != null,
        what: "the chat to load",
      );
    }
    final voice = container.read(voiceControllerProvider.notifier);
    await voice.start(chatId);
    return voice;
  }

  /// Turns that stay open until the test lets them go.
  Completer<void> holdTurns() {
    final hold = backend.hold = Completer<void>();
    addTearDown(() {
      backend.hold = null;
      if (!hold.isCompleted) hold.complete();
    });
    return hold;
  }

  /// A whole chat on disk, conversation and all.
  Future<void> writeChat(Chat chat, {bool finished = true}) =>
      writeChatVia(repo, chat, finished: finished);

  /// A chat's own overrides, written the way the chat settings page writes them.
  Future<void> seedChatMeta(String chatId, ChatMeta meta) =>
      container.read(chatStoreProvider).saveMeta(chatId, meta);

  /// A seeded chat made temporary at the chat level. `reanchor` is the
  /// load-bearing half: without it the TTL has nothing to count from and the
  /// chat is silently not temporary, which every assertion about one then
  /// passes for the wrong reason.
  Future<void> makeTemporary(
    ChatState state, {
    TempChatTtl ttl = TempChatTtl.hours24,
  }) async {
    await seedChatMeta(state.id, ChatMeta(tempChatTtl: ttl));
    await repo.saveState(state, reanchor: true);
  }

  Future<ChatMeta> savedMeta(String chatId) =>
      container.read(chatStoreProvider).loadMeta(chatId);

  /// Pump [child] as the whole app. [settle] is for a widget that never comes
  /// to rest — a spinner runs forever, and settling on one times out.
  /// It wraps in `FocusFollowsKeyboard` because `main` does, and draws under the
  /// app's own palette because `main` does — a page that paints itself a colour
  /// of its own is only visible against the real one. [brightness] is for the
  /// widgets that pick a colour per palette rather than reading one out of the
  /// scheme.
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
          // host (Android by default) paints as a fragment shader the CPU
          // rasterizes: every tap was tens of milliseconds a frame for as long
          // as the sparkle ran, seconds a test, and no assertion looks at it.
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

  /// A finished reply holding [markdown], which is the only state that renders
  /// it — a streaming one shows raw text.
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
  }
}

/// A real [SyncHub] with nothing under it: an in-memory registry and secret
/// store, and no signaling, so it binds no socket and dials nothing. What the
/// Sync page reads off one — the fingerprint, the peers, the pairing window —
/// is all its own, so faking the hub would only ever prove the fake.
Future<SyncHub> testSyncHub({
  DeviceRegistry? devices,
  AppSettings Function()? settings,
  String? hostname,
  RelayDial? relayDial,
  CloudBoard? cloudBoard,
  PeerLinkFactory? createLink,
}) async => SyncHub(
  identity: await SyncIdentity.load(FakeSecretStore()),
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

/// Put a whole chat on disk the way the app would have: its state, then its
/// conversation as the records a turn would have appended. There is no
/// whole-log write to call instead — see `ChatStore.append`.
Future<void> writeChatTo(
  ChatStore store,
  Chat chat, {
  bool finished = true,
}) async {
  await store.saveState(chat.state);
  await store.append(chat.state.id, _asWritten(chat.messages, finished));
}

/// The same through a [ChatRepository], which is what a UI or repository test
/// wants: `saveState` resolves the TTL and anchors it, so a chat written
/// straight to the store is one no turn could have produced.
Future<void> writeChatVia(
  ChatRepository repo,
  Chat chat, {
  bool finished = true,
}) async {
  await repo.saveState(chat.state);
  await repo.append(chat.state.id, _asWritten(chat.messages, finished));
}

/// The records, plus the one closing each reply. A log with no closing record
/// reads as a turn the process was killed in the middle of, which is the point
/// of `finished: false` and a surprise everywhere else. Stamped the way the
/// room writes every message: a reply that names no author is Athena's, and
/// a say that names no one was said to her.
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

/// Settle, giving the app's own file I/O real time as it goes: rounds of real
/// time and a frame until the disk owes no answer and nothing animates. The
/// disk is asked rather than guessed at ([TrackedDisk]), since a store write
/// started by a tap shows no spinner while it runs.
///
/// [least] rounds happen whatever the disk says, for what is real work and not
/// a file: an image decoding, a hash. Past [tries], a round still follows while
/// something animates, up to [limit] of real time; a disk that has not answered
/// by then fails the test.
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

/// Real time for what is in flight to land, then a frame to read it in. True
/// where the disk owed nothing on either side: an answer given during the
/// round is read in its frame, which may ask for more.
Future<bool> _round(WidgetTester tester) async {
  final before = TrackedDisk.busy;
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 5)),
  );
  await tester.pump(const Duration(milliseconds: 16));
  return !before && !TrackedDisk.busy;
}

/// [settleIo]'s rounds without the settle, for a page holding something that
/// never comes to rest — a live Bot Avatar: real rounds for the I/O, then a
/// frame, until [n] in a row in which the disk owed nothing, since what it
/// answers may start an animation of its own.
Future<void> frames(WidgetTester tester, [int n = 20]) async {
  var still = 0;
  while (still < n) {
    still = await _round(tester) ? still + 1 : 0;
  }
}

/// Pump until [done] holds, letting real file I/O run between frames, then
/// settle. For a tap whose effect lands on disk: [settleIo]'s rounds are a
/// guess at how long the I/O takes, and a loaded CI machine outlasts it. Bound
/// by real time, and fails rather than returning, so a slow run waits and a
/// broken one says what never came.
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

/// Pump until [work] completes, letting real file I/O run in between. For a
/// future made on the fake clock, which [io] must not await even once it has
/// finished: it answers through the fake clock's microtasks, and nothing pumps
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

/// Run [body] where its file I/O can actually complete. A `testWidgets` body
/// runs on a fake clock, and the store is asynchronous now — awaiting a save
/// directly in one waits forever. Everything that reads or writes through the
/// store or the settings goes through here. Work already started on the fake
/// clock is [settleOn]'s.
Future<T> io<T>(WidgetTester tester, Future<T> Function() body) async {
  // Drain first. The store runs one operation at a time, so a read here would
  // queue behind a save the turn left in flight — and that save only advances
  // when the tree is pumped, which cannot happen from inside `runAsync`.
  await settleIo(tester);
  return (await tester.runAsync(body)) as T;
}

/// Type [text] into the composer and send it, then wait for the bubble.
///
/// Two things here are not obvious and were re-derived at every call site
/// before this was shared. The bare `pump` is required: the send button builds
/// off a `ValueNotifier` and is dead until the frame after the field has
/// something in it. And the wait is for the bubble rather than for [text],
/// which is still in the field this pump is clearing — and rather than
/// `settleIo`, which would find an idle tree and stop while the chat was being
/// written, there being no spinner up until a turn starts.
Future<void> sendMessage(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(TextField).last, text);
  await tester.pump();
  await tester.tap(find.byIcon(Icons.send));
  await pumpUntil(tester, find.byType(MessageBubble));
  await settleIo(tester);
}

/// Pump until [until] matches, letting real file I/O run in between. A widget
/// test's clock is fake and never advances it, so anything read off disk needs
/// real time and a rebuild interleaved by hand. Fails where nothing ever does.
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

/// A chat parked mid-turn with [event] delivered and [until] on screen. The
/// turn is held open the way a real one is while the agent waits to be told
/// something, so the composer is gone and answering is the only way on.
/// Returns the chat's id.
///
/// Shared by everything that draws turn-scoped view state — approvals,
/// questions, and whatever asks next — since the ten lines that get a chat into
/// that position are the same ten every time.
Future<String> heldTurn(
  WidgetTester tester,
  TestApp app, {
  required AgentEvent event,
  required Finder until,
  String prompt = "get on with it",
  EdgeInsets bars = EdgeInsets.zero,
}) async {
  app.backend.scriptedEvents = [event];
  app.holdTurns();

  final chat = await io(tester, () => app.repo.createChat());
  final id = chat.state.id;
  app.container.read(selectedChatIdProvider.notifier).select(id);
  await app.pump(
    tester,
    underSystemBars(bars, const ChatPage()),
    settle: false,
  );
  await pumpUntil(tester, find.byType(Composer));
  await io(
    tester,
    () => app.container.read(chatControllerProvider(id).notifier).send(prompt),
  );
  await pumpUntil(tester, until);
  return id;
}

/// Android's back key, as the engine reports it. True if something in the app
/// handled it; false is the app being left.
///
/// This asks the framework directly, which is a step further in than a real
/// press gets: Android only forwards one while the framework has said it wants
/// it. [frameworkHandlesBack] is that half, and a test that presses without
/// watching it passes happily over a device that closes the app.
Future<bool> pressBack(WidgetTester tester) async {
  final handled = await tester.binding.handlePopRoute();
  await settleIo(tester);
  return handled;
}

/// Out of the providers editor to the page under it, where it is open: a
/// saved entry's editor stays open on it.
Future<void> leaveProvidersEditor(WidgetTester tester) async {
  if (find.byType(ProvidersEditorPage).evaluate().isNotEmpty) {
    await pressBack(tester);
  }
  expect(find.byType(ProvidersEditorPage), findsNothing);
}

/// Every answer the framework has given the platform about who owns the back
/// key, newest last. Android keeps its own back callback disabled while the
/// latest is false, so the press finishes the activity instead of arriving.
///
/// Install it before the thing under test: this is what the app *said*, not
/// what it would have done if asked.
///
/// It resumes the app as well, because a test starts with no lifecycle state at
/// all and `WidgetsApp` deliberately says nothing to the engine until there is
/// one — so without this the list is empty however the app behaves. And it
/// takes `SystemChannels.platform` over for the test, which `Clipboard` and
/// `HapticFeedback` ride too.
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

/// Everything the app put on the clipboard, in order. Takes
/// `SystemChannels.platform` over for the test, the same way
/// [frameworkHandlesBack] does — so a test wanting both wants one of them.
/// [html] collects each rich copy's HTML document beside it.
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

/// A mouse drag from [from] to [to] — [to] null collapses the selection at
/// [from] — and Ctrl+C over it. The whole of what a selection-copy test
/// varies in is the two positions; the gesture, the pump between them and
/// the key sequence are the same every time. The copy is settled in real
/// rounds, since a formula in it is drawn to a picture first, and drawing
/// only advances on the real clock.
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
/// of the window, and nothing else. [up] false is it going away — which on
/// Android is the whole of what a back gesture says about it.
Future<void> softKeyboard(WidgetTester tester, {required bool up}) async {
  addTearDown(tester.view.resetViewInsets);
  tester.view.viewInsets = FakeViewPadding(bottom: up ? 300 : 0);
  await tester.pump();
}

/// The two models a ready voice session needs: what the voice tests install
/// through `TestApp.create(voiceModels: ...)` and pick through
/// [TestApp.pickVoiceModels]. One pair rather than a copy per test, and named
/// halves rather than a set, because a copy that installs one id and picks
/// another leaves voice mode reading "not ready" — and every assertion under
/// it then takes the settings branch instead of failing.
const voiceModelPair = (recognition: "whisper-tiny", speech: "piper-en_US-amy");

/// The same pair as a set, which is the shape `TestApp.create` installs.
final voiceModelIds = {voiceModelPair.recognition, voiceModelPair.speech};

/// What About reads. Nothing serves `version.json` under `flutter test`, so a
/// test that asserts on the version asserts on this — see `appVersion` in
/// `core/platform/`.
const testAppVersion = "1.2.3";

/// Whether [button] would do anything if it were pressed. A dead one is still
/// drawn and still hit by a tap, so its callback is the only thing that says so.
///
/// `IconButton` is not a `ButtonStyleButton`, which is why this asks twice.
bool enabled(WidgetTester tester, Finder button) =>
    switch (tester.widget(button)) {
      IconButton(:final onPressed) => onPressed != null,
      ButtonStyleButton(:final onPressed) => onPressed != null,
      final other => throw ArgumentError("not a button: ${other.runtimeType}"),
    };

/// An icon button by the tooltip on it, which is how most of them are named.
Finder buttonTipped(String tooltip) => find.ancestor(
  of: find.byTooltip(tooltip),
  matching: find.byType(IconButton),
);

/// Whether [field] holds the caret. A `TextField` here has no `FocusNode` of its
/// own, so the node to ask is the `EditableText`'s inside it — which is also
/// what a `SelectableText` is built out of.
bool holdsCaret(WidgetTester tester, Finder field) => tester
    .widget<EditableText>(
      find.descendant(of: field, matching: find.byType(EditableText)),
    )
    .focusNode
    .hasFocus;

/// Run the test in a window of [size], put back when it ends. Anything
/// asserting about a layout either side of a breakpoint needs one; forgetting
/// the reset leaks the size into a later test.
void useWindow(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

/// The app under system bars, the way Android draws it: the window is the whole
/// screen and what the status and navigation bars cover is [padding].
Widget underSystemBars(EdgeInsets padding, Widget child) => Builder(
  builder: (context) => MediaQuery(
    data: MediaQuery.of(
      context,
    ).copyWith(padding: padding, viewPadding: padding),
    child: child,
  ),
);

/// Bring [target] into view. A page taller than the test window builds only
/// the part of itself that shows, so the finders cannot see the rest.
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
  // exists, which can leave half of it under the edge of the window.
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
}

/// A project's own skills or agents page.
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

/// The settings page opened on [category]. A default would mean two different
/// pages depending on which test file is being read, so it is named at every
/// call site.
Future<void> pumpSettings(
  WidgetTester tester,
  TestApp app,
  SettingsCategory category,
) async {
  await app.pump(tester, const SettingsPage());
  await openCategory(tester, category);
}

/// A settings category's tile by its label, in the panel or the list of them.
Finder tile(String label) => find.widgetWithText(ListTile, label);

/// The settings page at its Appearance section, which is in General and far
/// enough down a test window to need scrolling to. Shared by the two files that
/// test what is in it.
Future<void> pumpAppearance(WidgetTester tester, TestApp app) async {
  await pumpSettings(tester, app, SettingsCategory.general);
  await scrollTo(tester, find.text("Appearance"));
}

/// Move the settings page to [category]. Wide, the categories are a panel and
/// the tap only swaps what is beside it; narrow, they are the page and each
/// category is pushed over it — so getting to another one means going back to
/// the list first, which is what the bar's title says.
Future<void> openCategory(
  WidgetTester tester,
  SettingsCategory category,
) async {
  if (find.widgetWithText(AppBar, "Settings").evaluate().isEmpty) {
    await pressBack(tester);
  }
  final categoryTile = tile(category.label.english);
  // Coming back from a far-down category, the one wanted can be above the
  // viewport, off the top of the list's extent. A drag down finds the top,
  // where [scrollTo]'s drag-up cannot.
  if (categoryTile.evaluate().isEmpty) {
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 400));
    await tester.pumpAndSettle();
  }
  // [scrollTo] answers every state left above it: not built, it drags up from
  // the list's top; built, it only brings what is there to a tappable place —
  // which a tile sitting in the cache extent past the window's edge still
  // needs. Its drag-up is the reason the drag-down runs first: without the
  // tile built it would align the list so far up that the categories above
  // fall out of the tree and leave the next call with nothing to tap.
  await scrollTo(tester, categoryTile);
  await tester.tap(categoryTile);
  await settleIo(tester);
}

/// The settings switch row titled [title]; a tap on it flips the switch.
Finder settingSwitch(String title) =>
    find.widgetWithText(ResettableSwitch, title);

/// The switch on the row [row] finds: its value, and whether it can flip.
Switch switchOn(WidgetTester tester, Finder row) => tester.widget<Switch>(
  find.descendant(of: row, matching: find.byType(Switch)),
);

/// Open the model dropdown. Scoped to the field labelled [label] — the LLMs
/// page has two pickers of the same type, and the chat settings page three —
/// defaulting to the one under "LLM".
/// Open the catalog of the model picker under the field labelled [label].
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

/// Item labels of the open dropdown popup, which renders in its own ListView
/// above the page's.
/// Open the catalog of the [ModelPicker] [field] finds — the only one where
/// it is null.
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

List<String?> popupLabels(WidgetTester tester) => tester
    .widgetList<Text>(
      find.descendant(
        of: find.byType(ListView).last,
        matching: find.byType(Text),
      ),
    )
    .map((t) => t.data)
    .toList();

/// Give whatever is still in flight a chance to land. The predicate may be
/// async, since some of what lands has to be read back off disk.
///
/// The ceiling is generous because it costs nothing: this returns the moment
/// the condition holds, so only a genuine failure ever pays it. At 200ms the
/// title call was occasionally still in flight on a machine running the rest
/// of the suite alongside it, which is what CI always is.
///
/// For `test`, not `testWidgets`: it waits on the real clock, which a widget
/// test's fake one only advances when the tree is pumped.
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

/// A data directory that cleans itself up when the test ends. `forDirectory`
/// deliberately creates nothing, and every caller needs the default project's
/// directories — made with `dart:io` so this stays synchronous.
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
    // needs the parent writable, so give it back before tearing down.
    // Windows' read-only attribute does not stop a deletion this way.
    if (!Platform.isWindows) {
      try {
        Process.runSync("chmod", ["-R", "u+w", tmp.path]);
      } catch (_) {}
    }
    tmp.deleteSync(recursive: true);
  });
  return config;
}

/// A data directory in memory, for a test the disk is incidental to: a write
/// nobody awaited, as a listener's, has no directory to outlive.
AppConfig memoryConfig() {
  final config = AppConfig.forDirectory(MemoryFileSystem(), "/data");
  config.fs.directory(config.chatsDir()).createSync(recursive: true);
  config.fs.directory(config.projectWorkspaceDir()).createSync(recursive: true);
  return config;
}

/// An empty temp directory, torn down when the test ends — for a file a test
/// stages outside any data directory.
Directory tempDir([String prefix = "agent_chat_test_"]) {
  final dir = Directory.systemTemp.createTempSync(prefix);
  addTearDown(() => dir.deleteSync(recursive: true));
  return dir;
}

/// A data directory [AppConfig.load] made from nothing, the state a first
/// launch is in — unlike [tempConfig], which builds the folders itself.
Future<AppConfig> loadedTempConfig() =>
    AppConfig.load(const LocalFileSystem(), tempDir().path);

/// Reload a project's prompt library and settle, so what a page draws reflects
/// what is on disk rather than the test's seeded library. The reload is real
/// file I/O, so it goes through `runAsync`; [settle] turns the settle off for
/// the case that wants the library swapped while the page is left pumping.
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

/// Write a skill the library will offer, the shape `loadSkillDirectories`
/// reads: one folder, one `SKILL.md` with conforming frontmatter. The folder
/// name is the skill's name, as the spec requires the two to match.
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

/// The text of the open [PromptEditor], anchored to it: a route under
/// another is still in the tree, and its editors with it.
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

/// [label] run from the settings list row titled [title]: its button where
/// the row draws its few side by side, its menu's item where they are many.
Future<void> rowAction(
  WidgetTester tester,
  String title,
  String label, {
  bool settle = true,
}) async {
  final row = find.widgetWithText(ListTile, title);
  await scrollTo(tester, row);
  final button = find.descendant(
    of: row,
    matching: find.widgetWithText(TextButton, label),
  );
  if (button.evaluate().isNotEmpty) {
    await tester.tap(button);
  } else {
    await openRowMenu(tester, title);
    await tester.tap(find.text(label).last);
  }
  if (settle) {
    await settleIo(tester);
  } else {
    await frames(tester);
  }
}

/// The menu of the settings list row titled [title] open, where it has one:
/// what the row offers is then either on it or in the menu.
Future<void> openRowMenu(WidgetTester tester, String title) async {
  final row = find.widgetWithText(ListTile, title);
  await scrollTo(tester, row);
  final menu = find.descendant(of: row, matching: find.byTooltip("More"));
  if (menu.evaluate().isEmpty) return;
  await tester.tap(menu);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}
