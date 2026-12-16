import "dart:async";

import "package:clock/clock.dart";
import "package:collection/collection.dart" show IterableExtension;
import "package:flutter/foundation.dart";
import "package:flutter/services.dart" show rootBundle;
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_riverpod/misc.dart" show ProviderListenable;
import "package:http/http.dart" as http;
import "package:uuid/uuid.dart";
import "package:entoli_core/model/config.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/settings/setting.dart";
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
import "package:entoli_core/model/profile.dart";
import "package:entoli_core/model/project_settings.dart";
import "package:entoli_core/model/provider_usage.dart";
import "package:entoli_core/model/project.dart"
    show ProjectRef, emptyChatQuestionFor, everyProject, omadaFor;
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
import "package:entoli_core/model/voice_style.dart";
import "package:entoli_core/model/voice_model_store.dart";
import "package:entoli_core/model/workspace.dart" show Workspace;
export "package:entoli_core/transcript/handoff.dart";
import "package:entoli_core/agent/llm/hosted_models.dart" show ModelHost;
import "package:entoli_core/model/room/turn.dart"
    show Backoff, exponentialBackoff;
import "package:entoli_core/agent/llm/providers/provider.dart"
    show LlmProvider, resolveIn;
import "package:entoli_core/agent/builtin_backend.dart";
import "package:entoli_core/store/linked_instructions_store.dart";
import "package:entoli_core/store/prompts/prompt_sources.dart" show promptTiers;

import "app/app_menus.dart";
import "app/settings/model_roles.dart";
import "../core/platform/platform.dart"
    show createFileWatches, createPromptSources, processEnv, setupComplete;
import "data/builtin/llm/on_device_provider.dart" show OnDeviceProvider;
import "data/builtin/llm/providers/presets.dart"
    show CliProvider, cliProviderPresets, providerOf, withPresetDefaults;
import "data/local/apple_fm.dart" show AppleFm;
import "data/local/local_engine.dart";
import "data/local/file_trigger_store.dart";
import "data/bot_avatar_library.dart";
import "data/model_catalog.dart" show ModelCatalogRefresher;
import "data/tls.dart" show tlsClient;
import "data/prompts/agent_pictures.dart";
import "data/local/local_prefill.dart";
import "data/local/byte_repair_store.dart";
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

/// Where the shell for [workspace] is standing, live: what the composer's bar
/// draws while a `!` command is being typed. [workspaceHome] is the project
/// workspace the turns are handed as their home, only what the shell needs to
/// word the guest's own fallback for it. Null where there is no workspace to
/// ask about, or the shell holds no session for one — which the composer
/// falls back to the guest's view of the workspace itself for.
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

/// One per config, since the store's queue is what keeps two pages' saves
/// from overwriting each other.
final linkedInstructionsStoreProvider = Provider(
  (ref) => LinkedInstructionsStore(ref.watch(appConfigProvider)),
);

/// The client the marketplace's fetches ride. An override in tests, so the
/// suite answers the URLs rather than the binding's all-400s stand-in.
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

/// What a live conversation's audio runs over.
final liveVoiceProvider = Provider<LiveVoice>(
  (ref) => throw UnimplementedError(),
);
final assistantLaunchProvider = Provider<AssistantLaunch>(
  (ref) => throw UnimplementedError(),
);

/// Every `entoli://` link: the one that launched the app, then each after.
/// Bound in `main` to `entoli_links`; a test binds a stream of its own.
final appLinksProvider = Provider<Stream<Uri>>(
  (ref) => throw UnimplementedError(),
);

/// Where a URL leaves the app, for a page that sends the user elsewhere by
/// one rather than through the `LinkOpener`.
final linkLauncherProvider = Provider<LinkLauncher>(
  (ref) => throw UnimplementedError(),
);

/// Where a share link goes to be sent on. Bound in `main` to `entoli_share`.
final shareSheetProvider = Provider<ShareSheet>(
  (ref) => throw UnimplementedError(),
);

/// The camera a pairing code is scanned with. Bound in `main` to
/// `entoli_scanner`.
final codeScannerProvider = Provider<CodeScanner>(
  (ref) => throw UnimplementedError(),
);
final voiceModelStoreProvider = Provider<VoiceModelStore>(
  (ref) => throw UnimplementedError(),
);

/// Which models a pick can name and get something that works: what is on disk,
/// plus the system-engine sentinels on a device that has those engines. One set
/// rather than a set and a question beside it — every gate here asks "is this
/// pick usable", and a second mechanism for the native half would be a second
/// thing each of them had to remember.
///
/// Read once before the app is built and kept in step after that by whatever
/// installs or deletes one — the bargain [promptLibraryProvider] makes, for the
/// reason it makes it. Asked lazily this is a disk scan and a channel call, and
/// until they answered every reader would be told "none": a button drawn from
/// it would be drawn wrong for those frames, and a button's callback, which
/// reads rather than watches, would be wrong on the first press however long
/// the app had been open.
class InstalledVoiceModels extends InstalledIds {
  InstalledVoiceModels(super.seed, {this.system = const {}});

  /// The sentinels this device can honour. Held rather than folded into the
  /// seed, because a re-scan reads the store and would otherwise drop them.
  /// What a device with no engines answers is an empty set — see
  /// [Voice.hasEngineInstalls] for the platform question the missing-engine
  /// block is drawn from instead.
  final Set<String> system;

  @override
  Future<Set<String>> scan() async => {
    ...await ref.read(voiceModelStoreProvider).installed(),
    ...system,
  };
}

/// Which of a catalog's ids are installed and whole: seeded before the app is
/// built, and [refresh]ed by whatever installs or deletes one — the only thing
/// that changes the answer. A lazy scan would draw every row "not installed"
/// first.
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

/// Which distributions are installed, for the Terminal page's rows.
class InstalledRootfs extends InstalledIds {
  InstalledRootfs(super.seed);

  @override
  Future<Set<String>> scan() => ref.read(rootfsStoreProvider).installed();
}

final installedRootfsProvider = NotifierProvider<InstalledRootfs, Set<String>>(
  () => InstalledRootfs(const {}),
);

/// The Byte Repair tooling store, overridden in `main` with one that knows the
/// cache directory. Throws until then, the way `rootfsStoreProvider` does.
final byteRepairStoreProvider = Provider<ByteRepairStore>(
  (ref) => throw UnimplementedError(),
);

/// The version of each tool the setup installs (ESBMC, make, gh, Python), or null
/// where one is not installed. Refreshed by the settings page after a setup run.
///
/// What is on the machine, asked of it whatever the setup marker says: the
/// marker unlocks the project's chats, and follows from a setup, not the
/// other way round. Only where there is nothing to ask — no Linux on a phone,
/// nowhere to install on the host — is every row "Not installed" unasked.
final byteRepairToolVersionsProvider = FutureProvider<Map<String, String?>>((
  ref,
) async {
  // Asked again when another Linux is picked, which is where they would be.
  ref.watch(appSettingsProvider.select((s) => s.rootfsId));
  final store = ref.watch(byteRepairStoreProvider);
  final shell = ref.watch(shellProvider);
  if (store.capabilityBanner != null || !shell.canRunCommands) {
    return {for (final tool in ByteRepairStore.tools.keys) tool: null};
  }
  return store.runToolVersions(shell);
});

/// Whether a project requiring setup has been set up. True for projects that
/// don't require setup (the common case); for one that does, asks the platform
/// about the `.setup-complete` marker in the project's directory. Invalidated
/// by the settings page after Run Setup or Delete.
///
/// The marker, the host's binary check and the guests' env question are the
/// platform side's (`setupComplete`) — this watch is only for
/// *rebuilds* on an env change, so switching the Terminal settings' pick
/// moves the bar without a marker write.
final setupCompleteProvider = Provider.family<bool, String?>((ref, project) {
  final spec = builtinProjectOf(project);
  if (spec?.requiresSetup != true) return true;
  final rootfsId = ref.watch(appSettingsProvider.select((s) => s.rootfsId));
  return setupComplete(
    ref.watch(appConfigProvider),
    project,
    ref.watch(byteRepairBinDirProvider),
    runsCommands: ref.watch(linuxHostProvider).runsCommandsWith(rootfsId),
  );
});

/// Where Byte Repair's fetched tools land on the host — the directory both
/// the turns' driver injects on PATH and `setupComplete` asks after. Resolved
/// once in `main` beside the cache directory; null where there is none.
final byteRepairBinDirProvider = Provider<String?>((ref) => null);

/// Apple's on-device model: null where this device has none. Overridden in
/// `main`.
final appleFmProvider = Provider<AppleFm?>((ref) => null);

/// This device's models as one provider, built once: it reads the settings
/// and what is installed when asked, so the client the registry caches from
/// it never holds a stale one.
final onDeviceModelsProvider = Provider<OnDeviceProvider>(
  (ref) => OnDeviceProvider(
    ref.watch(localEngineProvider),
    () => ref.read(appSettingsProvider),
    voices: () => ref.read(installedVoiceModelsProvider),
  ),
);

/// What runs downloaded models here, and nothing where no build of one reached
/// it. Overridden in `main`, since resolving it is a channel round trip and
/// every reader of this is synchronous.
final localEngineProvider = Provider<LocalEngine>(
  (ref) => const NoLocalEngine(),
);

/// Which on-device models are downloaded.
class InstalledLocalModels extends InstalledIds {
  InstalledLocalModels(super.seed);

  @override
  Future<Set<String>> scan() => ref.read(localEngineProvider).store.installed();
}

final installedLocalModelsProvider =
    NotifierProvider<InstalledLocalModels, Set<String>>(
      () => InstalledLocalModels(const {}),
    );

/// What is loaded on the device and how far each one has got. A notifier over
/// the port's own [ValueListenable] rather than a second copy of the state:
/// what starts a model is a turn asking for one, so the settings page is
/// watching something it did not start.
class LocalLlmStatus extends Notifier<List<LocalLlmState>>
    with ListenableValue {
  @override
  List<LocalLlmState> build() => bridge(ref.watch(localEngineProvider).running);
}

final localLlmStateProvider =
    NotifierProvider<LocalLlmStatus, List<LocalLlmState>>(LocalLlmStatus.new);

/// The on-device prompt warm-up, or null where there is no server to warm
/// against — every platform but Android, and an Android whose build shipped no
/// model server. Overridden in `main`, where the shell that words the system
/// prompt and the foreground service that shows its notification both are.
final localPrefillProvider = Provider<LocalPrefill?>((ref) => null);

/// What the warm-up is doing, for the settings page to draw. A notifier over
/// the port's own [ValueListenable], like [localLlmStateProvider] beside it.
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

/// Drives the warm-up from the settings that decide it: when the default model
/// is a downloaded on-device one and prefill is on, warm it; anything else
/// calls it off. Read once at startup, like [turnKeepAliveProvider] — it sets
/// up its listeners rather than rebuilding, so it keeps reacting when nothing
/// is watching it.
final localPrefillTriggerProvider = Provider<void>((ref) {
  final prefill = ref.watch(localPrefillProvider);
  if (prefill == null) return;
  void sync() {
    final target = _prefillTarget(
      ref.read(appSettingsProvider),
      ref.read(installedLocalModelsProvider),
    );
    if (target != null) {
      prefill.warm(target);
    } else {
      prefill.cancel();
    }
  }

  ref.listen(appSettingsProvider, (_, _) => sync());
  ref.listen(installedLocalModelsProvider, (_, _) => sync());
  sync();
});

/// The model to warm, or null when nothing should be: the default model, where
/// it is a downloaded on-device one and the user has asked for this.
String? _prefillTarget(AppSettings settings, Set<String> installed) {
  if (!settings.localModelPrefill) return null;
  if (settings.defaultProviderId != localProviderId) return null;
  final id = settings.defaultModelId;
  if (id == null || !installed.contains(id)) return null;
  return id;
}

/// How this device runs a Linux, and so what the Terminal page offers and
/// which image a download fetches. Read once at startup — it cannot change
/// while the app runs. See [LinuxHost].
final linuxHostProvider = Provider<LinuxHost>((ref) => const NoLinux());

/// What About says this build is. Read once at startup beside the ABI, and null
/// where the bundle would not answer — see `appVersion` in `core/platform/`.
final appVersionProvider = Provider<String?>((ref) => null);

/// What keeps commands in while no Linux is picked: the session's terminal
/// environment's answer.
final terminalConfinementProvider = Provider<Confinement>(
  (ref) => Confinement.none,
);

/// What this build can do about a newer release of itself: the three desktops
/// answer with the real platform half, everything else is the one that cannot.
/// Overridden in `main` beside the rest of the platform ports.
final appUpdateHostProvider = Provider<AppUpdateHost>(
  (ref) => const UnavailableAppUpdateHost(),
);

/// The menu bar, where the platform has one. Overridden in `main` beside the
/// rest of the platform ports.
final appMenusProvider = Provider<AppMenus>((ref) => const NoAppMenus());

/// Overridden in `main` on the phones, where the page opens inside the app.
final signInPagesProvider = Provider<SignInPages>(
  (ref) => const NoSignInPages(),
);

/// The browser the agent drives, the same instance the backend holds: the
/// settings page closes it before replacing the embedded one under it.
final agentBrowserProvider = Provider<AgentBrowser>(
  (ref) => const UnavailableAgentBrowser(),
);

/// The device's integrations and their switches, the same instance the
/// backend reads at each turn. Overridden in `main` with what this platform
/// implements; a device with none has an empty list and no Settings page.
final deviceIntegrationsProvider = Provider<DeviceIntegrations>(
  (ref) => DeviceIntegrations(ref.watch(appConfigProvider), const []),
);

/// The chats the sidebar shows as busy: a turn running in it, or its browser
/// tab open — a chat whose browser is up is active between turns too, and
/// with the browser hidden nothing else says so.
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

/// What voice mode listens and speaks with, as the catalog page offers it:
/// an on-device model under [localProviderId], a provider's under its id.
ModelChoice voiceRecognitionChoice(AppSettings s) =>
    _voiceRecognitionSlot.of(s);

ModelChoice voiceSpeechChoice(AppSettings s) => _voiceSpeechSlot.of(s);

const _voiceRecognitionSlot = ModelSlot(
  (
    provider: SettingKeys.voiceRecognitionProviderId,
    model: SettingKeys.voiceRecognitionModelId,
  ),
  suggested: suggestedRecognition,
  listed: false,
);

const _voiceSpeechSlot = ModelSlot(
  (
    provider: SettingKeys.voiceSpeechProviderId,
    model: SettingKeys.voiceSpeechModelId,
  ),
  suggested: suggestedSpeech,
  listed: false,
);

ModelChoice voiceLiveChoice(AppSettings s) =>
    (providerId: s.voiceLiveProviderId, modelId: s.voiceLiveModelId);

ModelChoice voiceTalkerChoice(AppSettings s) =>
    (providerId: s.voiceTalkerProviderId, modelId: s.voiceTalkerModelId);

/// [choice] as a ref, where it names a model.
ModelRef? refOf(ModelChoice choice) => switch (choice) {
  (providerId: final String providerId, modelId: final String modelId) => (
    providerId: providerId,
    modelId: modelId,
  ),
  _ => null,
};

/// The model each provider suggests for one of voice mode's pickers, which is
/// what its Default entry there resolves to.
String? suggestedRecognition(LlmProviderConfig config) =>
    providerOf(config).transcriptionModel;

String? suggestedSpeech(LlmProviderConfig config) =>
    providerOf(config).speechModel;

String? suggestedLive(LlmProviderConfig config) => providerOf(config).liveModel;

/// [choice] as the model it comes to: the one it names, or for a provider's
/// Default entry the one that provider [suggested]. Null where it comes to
/// none.
ModelRef? _pickOf(
  AppSettings s,
  ModelChoice choice,
  String? Function(LlmProviderConfig) suggested,
) {
  final (:providerId, :modelId) = choice;
  if (providerId == null) return null;
  final provider = s.llmProviders.firstWhereOrNull((p) => p.id == providerId);
  final model = modelId ?? (provider == null ? null : suggested(provider));
  return model == null ? null : (providerId: providerId, modelId: model);
}

/// What each of voice mode's settings comes to.
ModelRef? voiceRecognitionPick(AppSettings s) =>
    _pickOf(s, voiceRecognitionChoice(s), suggestedRecognition);

ModelRef? voiceSpeechPick(AppSettings s) =>
    _pickOf(s, voiceSpeechChoice(s), suggestedSpeech);

ModelRef? voiceLivePick(AppSettings s) =>
    _pickOf(s, voiceLiveChoice(s), suggestedLive);

ModelRef? voiceTalkerPick(AppSettings s) =>
    _pickOf(s, voiceTalkerChoice(s), LlmProviderConfig.lightDefaultOf);

/// What a voice session is started with. Null halves are nothing usable: no
/// pick, or one no provider serves as that kind on this platform.
({Hearing? hearing, Speaking? speaking}) voicePicks(
  AppSettings settings,
  AgentBackend backend,
) {
  final hears = voiceRecognitionPick(settings);
  final speaks = voiceSpeechPick(settings);
  return (
    hearing: hears == null
        ? null
        : backend.resolveModel<TranscriptionModel>(hears)?.hearing,
    speaking: speaks == null
        ? null
        : backend
              .resolveModel<SynthesisModel>(speaks)
              ?.speaking(voice: settings.voiceSpeechVoice),
  );
}

/// The model a live conversation is held by, or null: none picked, or none a
/// provider serves as that kind.
SpeechToSpeechModel? liveVoiceModel(
  AppSettings settings,
  AgentBackend backend,
) {
  final pick = voiceLivePick(settings);
  return pick == null ? null : backend.resolveModel<SpeechToSpeechModel>(pick);
}

/// Every provider the app can reach, and the one list of them: the backend's
/// registry runs models from it, and the pickers and gates resolve picks
/// against it. What the user configured, after the models on this device —
/// composed here rather than written into `settings.json` because they have no
/// address to write.
///
/// **First in the list, and that decides a collision**: `localProviderId` is
/// the app's name, and so is `appleProviderId` — a `settings.json` that
/// happens to use either is shadowed rather than allowed to take the models'
/// own endpoint away from them.
///
/// A new list whenever an install changes, though the on-device provider is
/// the same one, so what watches this sees a download land.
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

/// [choice] as the [T] some provider serves on this platform, or null. A
/// system-engine pick is served only where the device has the engine, so a
/// settings file carried off a phone does not light up voice on a machine
/// that cannot use it.
T? _resolved<T extends Model>(
  Ref ref,
  ModelRef? Function(AppSettings) setting,
) {
  final pick = ref.watch(appSettingsProvider.select(setting));
  if (pick == null) return null;
  final host = ModelHost.resolving(
    cutsUtterances: ref.watch(voiceProvider).hasModelCatalog,
  );
  return resolveIn<T>(ref.watch(modelProvidersProvider), pick, (_) => host);
}

/// The voice picks as what they resolve to, for the settings that depend on
/// which kind of model each is. Resolved to look at, not to run: a session
/// gets its own from the backend.
final pickedRecognitionProvider = Provider<TranscriptionModel?>(
  (ref) => _resolved<TranscriptionModel>(ref, voiceRecognitionPick),
);

final pickedSpeechProvider = Provider<SynthesisModel?>(
  (ref) => _resolved<SynthesisModel>(ref, voiceSpeechPick),
);

/// Whether a message can be read out: a speech model picked that a provider
/// serves. Half of [voiceReadyProvider], because reading a message out needs
/// nothing to hear with.
final speechReadyProvider = Provider<bool>(
  (ref) => ref.watch(pickedSpeechProvider) != null,
);

final pickedLiveVoiceProvider = Provider<SpeechToSpeechModel?>(
  (ref) => _resolved<SpeechToSpeechModel>(ref, voiceLivePick),
);

/// A voice picked by a provider's name for it: the setting that holds it, the
/// names to pick from, and what speaks a sample in it, null where nothing
/// can.
typedef NamedVoice = ({
  Setting<String> setting,
  List<String> voices,
  Speaking? sample,
});

/// The voice the speech model reads in, where it names its voices.
final readingVoiceProvider = Provider<NamedVoice?>((ref) {
  final speech = ref.watch(pickedSpeechProvider);
  if (speech == null || !speech.namesVoices) return null;
  final voice = ref.watch(
    appSettingsProvider.select((s) => s.voiceSpeechVoice),
  );
  return (
    setting: SettingKeys.voiceSpeechVoice,
    voices: speech.voices,
    sample: speech.speaking(voice: voice),
  );
});

/// The voice the speech-to-speech model answers in. Its sample is read by
/// its provider's speech model, which has the same voices by the same names:
/// a call opened to say one sentence would be the other way to hear it.
final answeringVoiceProvider = Provider<NamedVoice?>((ref) {
  final live = ref.watch(pickedLiveVoiceProvider);
  if (live == null) return null;
  final voice = ref.watch(appSettingsProvider.select((s) => s.voiceLiveVoice));
  final reader = _resolved<SynthesisModel>(
    ref,
    (s) => _pickOf(s, (
      providerId: live.ref.providerId,
      modelId: null,
    ), suggestedSpeech),
  );
  return (
    setting: SettingKeys.voiceLiveVoice,
    voices: live.voices,
    sample: reader?.speaking(voice: voiceAmong(live.voices, voice)),
  );
});

/// Whether the composer draws its voice button: the models of the style the
/// user picked are picked and usable. Anything less and pressing it could
/// only lead to an apology.
final voiceReadyProvider = Provider<bool>((ref) {
  final hearsAndSpeaks =
      ref.watch(speechReadyProvider) &&
      ref.watch(pickedRecognitionProvider) != null;
  return switch (ref.watch(appSettingsProvider.select((s) => s.voiceStyle))) {
    VoiceStyle.turns => hearsAndSpeaks,
    VoiceStyle.conversation =>
      hearsAndSpeaks && _resolved<ChatModel>(ref, voiceTalkerPick) != null,
    VoiceStyle.realtime => ref.watch(pickedLiveVoiceProvider) != null,
  };
});

/// The languages the device's own engines offer. A future rather than
/// something seeded at startup like [installedVoiceModelsProvider]: only the
/// settings page reads it, and answering it on Android means starting a
/// synthesiser to ask.
final systemVoiceLanguagesProvider = FutureProvider<List<VoiceLanguage>>(
  (ref) => ref.watch(voiceProvider).systemLanguages(),
);

/// The prompt library, per project: the default's is the base set every other
/// project inherits, and a project's own overrides a same-named default entry
/// for that project alone. Built once at startup and rebuilt only where
/// something on screen says the disk changed — the Skills page, importing or
/// deleting one. See "Skills and agents" in `packages/entoli_core/lib/model/AGENTS.md` for why it
/// is otherwise read once: nothing downstream waits on it, and a file added
/// behind the app's back reaches the next launch.
///
/// `null` is the default project, the way it is everywhere a project is named.
/// A project not yet seeded (one created after launch) falls back to the
/// default's library, which is exactly what it should resolve to until it has
/// overrides of its own — and the first `reload` builds its real one.
class PromptLibraryNotifier extends Notifier<PromptLibrary> {
  PromptLibraryNotifier(this.project, [this._initial]);

  final String? project;
  final PromptLibrary? _initial;

  @override
  PromptLibrary build() {
    final seeded = _initial;
    if (seeded != null) return seeded;
    if (project == null) return PromptLibrary.empty;
    // An unseeded project inherits the default's set, which is what it
    // resolves to until it has overrides of its own.
    return ref.read(promptLibraryProvider(null));
  }

  /// Read the sources again, and hand the backend its copy: the agent holds
  /// one of its own for the `task` tool and the skills it offers a turn.
  Future<void> reload() async {
    final next = await PromptLibrary.from(
      createPromptSources(ref.read(appConfigProvider), project: project),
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

/// Reload every project's library at once. The Skills page and a skill install
/// touch the default's directory (and possibly a project's), so a change has to
/// land everywhere rather than in the one the page happens to be looking at.
/// The project list comes from the cached [projectListProvider] rather than a
/// fresh directory walk, and the per-project reloads overlap since each reads
/// its own dir.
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

class AppSettingsNotifier extends Notifier<AppSettings> {
  late final AppConfig _config;

  @override
  AppSettings build() {
    _config = ref.watch(appConfigProvider);
    final loaded = AppSettings.load(_config);
    void catalogChanged() => unawaited(_keepModelsListed());
    ModelCatalog.notifier.addListener(catalogChanged);
    ref.onDispose(() => ModelCatalog.notifier.removeListener(catalogChanged));
    // What the device answers by itself is the default where nothing is
    // picked, a side at a time: voice mode works the moment the app is
    // installed, and a phone with a synthesiser and no recognition gets the
    // half it can do. Not saved, so the file stays as it was until the user
    // picks something, and one carried to a machine without the engines
    // means "no pick" again. This `build` may only run once, since `_config`
    // is initialised in it: the engines are read, not watched.
    final defaulted = loaded.copy();
    for (final MapEntry(key: role, value: own) in _device.entries) {
      final slot = _modelRoles.slotOf(role);
      // A short ask only while no provider is configured: once one is,
      // every save has carried this into the file, so a null after that is
      // the user's Off.
      if (slot.shortAsk && loaded.llmProviders.isNotEmpty) continue;
      // A provider picked with no model is its Default, not nothing.
      if (slot.of(loaded).providerId == null) slot.assign(defaulted, own);
    }
    // The presets' current default models, unsaved too: the next save writes
    // them.
    if (loaded.llmProviders.isNotEmpty) {
      defaulted.llmProviders = [
        for (final p in loaded.llmProviders) withPresetDefaults(p),
      ];
    }
    return defaulted;
  }

  /// What this device answers by itself: its small model for the short
  /// asks, and its own engines for voice where it has them.
  DeviceModels get _device {
    final system = ref.read(installedVoiceModelsProvider.notifier).system;
    final voices = ref.read(voiceProvider).nativePicks;
    ModelChoice? engine(String? id) => id != null && system.contains(id)
        ? (providerId: localProviderId, modelId: id)
        : null;
    return {
      if (ref.read(appleFmProvider)?.shortAsks case final apple?)
        for (final role in _shortAskRoles) role: apple,
      _voiceRecognitionSlot.keys: ?engine(voices?.recognition),
      _voiceSpeechSlot.keys: ?engine(voices?.speech),
    };
  }

  /// Stars [model], or takes its star back.
  Future<void> toggleFavourite(ModelRef model) => _update((s) {
    s.favouriteModels = s.favouriteModels.contains(model)
        ? [...s.favouriteModels.where((f) => f != model)]
        : [...s.favouriteModels, model];
  });

  Future<void> setReasoningEffort(ReasoningEffort value) =>
      _update((s) => s.reasoningEffort = value);

  /// A model described by hand, on the provider it is reached through. One of
  /// the same id there is replaced, and so is [replacing] — the provider and id
  /// an edit moved it from — in the same write.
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

  /// How many times a retryable turn failure is carried on automatically.
  Future<void> setTurnRetries(int value) =>
      _update((s) => s.turnRetries = value);

  /// How many handoff generations one Omada round may run, app-wide.
  Future<void> setOmadaMaxGenerations(int value) =>
      _update((s) => s.omadaMaxGenerations = value);

  /// The room's scheduling default for projects that picked none of their own.
  Future<void> setOmadaOrdering(OmadaOrdering? value) =>
      _update((s) => s.omadaOrdering = value);

  /// The step limit a direct turn runs under; null is the backend's default.
  Future<void> setTurnMaxSteps(int? value) =>
      _update((s) => s.turnMaxSteps = value);

  /// Whether the conversation is summarized at [setAutoCompactPercent]'s
  /// share of the window. The manual `/compact` needs nothing here.
  Future<void> setAutoCompact(bool value) =>
      _update((s) => s.autoCompact = value);

  /// The share of the window auto-compact acts at.
  Future<void> setAutoCompactPercent(int value) =>
      _update((s) => s.autoCompactPercent = value);

  /// Whether an export carries the provider keys.
  Future<void> setBackupProviderKeys(bool value) =>
      _update((s) => s.backupProviderKeys = value);

  /// Whether the auto-memory subsystem runs at all.
  Future<void> setAutoMemory(bool value) =>
      _update((s) => s.autoMemory = value);

  /// The user's profile (null clears it), how replies are worded, and whether
  /// they number the web pages they drew on: one write, since the profile
  /// page saves all three at once.
  Future<void> setReplyStyle({Profile? profile, Tone? tone, bool? citations}) =>
      _update(
        (s) => s
          ..profile = profile
          ..tone = tone ?? s.tone
          ..citations = citations ?? s.citations,
      );

  Future<void> setAppTheme(AppTheme theme) =>
      _update((s) => s.appTheme = theme);

  /// Whether the new-chat screen names the library's commands and agents as
  /// chips, or leaves the composer's menus as the only place they are named.
  Future<void> setShowCommandChips(bool value) =>
      _update((s) => s.showCommandChips = value);

  /// Which browser the agent drives; null turns its tools off.
  Future<void> setAgentBrowser(String? value) =>
      _update((s) => s.agentBrowser = value);

  /// Which project the assistant gesture opens a chat in. Null is the default
  /// project.
  Future<void> setAssistantProject(String? project) =>
      _update((s) => s.assistantProject = project);

  /// A pick from the model catalog; nothing picked is the device's.
  Future<void> setVoiceRecognition(ModelChoice choice) => _update(
    (s) => s
      ..voiceRecognitionProviderId = choice.providerId ?? localProviderId
      ..voiceRecognitionModelId = choice.modelId,
  );

  Future<void> setVoiceLive(ModelChoice choice) => _update(
    (s) => s
      ..voiceLiveProviderId = choice.providerId
      ..voiceLiveModelId = choice.modelId,
  );

  Future<void> setVoiceTalker(ModelChoice choice) => _update(
    (s) => s
      ..voiceTalkerProviderId = choice.providerId
      ..voiceTalkerModelId = choice.modelId,
  );

  /// Picking a different voice resets which of its speakers is used: speaker 40
  /// of Kokoro is nobody in a model with eight.
  Future<void> setVoiceSpeech(ModelChoice choice) => _update(
    (s) => s
      ..voiceSpeechProviderId = choice.providerId ?? localProviderId
      ..voiceSpeechModelId = choice.modelId
      ..voiceSpeaker = 0,
  );

  /// An on-device model, by catalog id.
  Future<void> setVoiceRecognitionModel(String? id) =>
      setVoiceRecognition((providerId: localProviderId, modelId: id));

  Future<void> setVoiceSpeechModel(String? id) =>
      setVoiceSpeech((providerId: localProviderId, modelId: id));

  /// Which language the system engines are asked for, or null for the
  /// device's. It reaches the next session rather than the one running: the
  /// language is in the intent a recognition is started with and in the
  /// synthesiser's own state, both settled when a session is built.
  Future<void> setVoiceLanguage(String? tag) =>
      _update((s) => s.voiceLanguage = tag);

  /// Whether the microphone waits for a button to be held. Reaches a session
  /// already running: the controller listens for it.
  Future<void> setVoicePushToTalk(bool on) =>
      _update((s) => s.voicePushToTalk = on);

  /// Which Linux the agent's commands run inside, or null for Android itself.
  /// It reaches the next command rather than the next turn: the shell resolves
  /// this per command.
  Future<void> setRootfs(String? id) => _update((s) => s.rootfsId = id);

  /// How many may be loaded at once. Lowering it does not stop anything: the
  /// cap is read when a model is asked for, so the extra one goes at the next
  /// turn rather than being killed under a chat that is mid-reply.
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

  /// How many cores the server runs on, or null for every big core. Reaches the
  /// next server, not the running one — the cap is read when a model loads.
  Future<void> setLocalThreads(int? threads) =>
      _applyLocal((s) => s.localModelThreads = threads);

  /// How many prompt prefixes to keep warmed on disk, null for the default
  /// (ten) and `0` for off.
  Future<void> setLocalKvCachePrompts(int? prompts) =>
      _applyLocal((s) => s.localModelKvCachePrompts = prompts);

  /// Stored, and then the model list is rebuilt. One field at a time and never
  /// a sibling: threading the others through every setter is what lets a value
  /// a picker is *showing* as Default be silently written back.
  ///
  /// Nothing is started or stopped here. What is running is reconciled against
  /// these when a turn next asks for a model — see [LocalLlm.serve] — so a
  /// device or context changed mid-reply does not pull the model out from under
  /// it.
  Future<void> _applyLocal(void Function(AppSettings) change) async {
    await _update(change);
    ref.invalidate(availableModelsProvider);
  }

  /// How long a temporary chat lives. App-level default; a project and a chat
  /// can override it, null clearing it. Re-anchors every chat to now so the
  /// badges appear immediately and the sidebar filter is current.
  Future<void> setTempChatTtl(TempChatTtl? ttl) async {
    await _update((s) => s.doc.set(SettingKeys.tempChatTtl, ttl));
    await ref.read(chatRepositoryProvider).reanchorAllTtl();
    ref.invalidate(chatListProvider);
  }

  /// The endpoints the agent can call, replacing any entry that shares an id;
  /// one with no id yet is added under a UUID of its own. The model list is
  /// rebuilt from them, so it is invalidated here rather than left showing the
  /// old one.
  ///
  /// [setKey] is the key decision in the dialog's own encoding — null leaves
  /// the stored key, `""` clears it, a string stores it — written before the
  /// state change whose rebuild reads the store.
  ///
  /// A new provider becomes what every still-unset role it suggests a model
  /// for resolves to — the same `_update` as the save, so it cannot land half
  /// done — until the user picks something themselves. A role the user has already picked is left
  /// where it is; importing a backup and other bulk writes stay on
  /// [setProviders], which adopts nothing.
  ///
  /// [adopt] goes further, and is what choosing a service by name means: it
  /// answers new chats whatever was picked before, and titles and the command
  /// classifier too where the device has no model of its own for them, each
  /// at the provider's own default for the role — the model ids are cleared,
  /// which is how a role names that default.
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
    if (setKey != null) {
      await ref
          .read(appSecretsProvider)
          .setProviderKey(provider.id, setKey.isEmpty ? null : setKey);
    }
    final existing = state.llmProviders;
    final isNew = existing.every((p) => p.id != provider.id);
    await _update((s) {
      s.llmProviders = List.unmodifiable([
        ...existing.where((p) => p.id != provider.id),
        provider,
      ]);
      if (isNew) {
        // Unset while a provider already suggests one is the user's Off.
        for (final slot in _modelRoles.slots) {
          if (slot.of(s).providerId == null &&
              slot.suggestedBy(provider) &&
              !existing.any(slot.suggestedBy)) {
            slot.assign(s, (providerId: provider.id, modelId: null));
          }
        }
      }
      if (adopt) _answerWith(s, provider.id);
    });
    ref.invalidate(availableModelsProvider);
  }

  /// [modelId] of [providerId] answering new chats, as [upsertProvider]'s
  /// `adopt` does, unless something already answers them: what a model the
  /// user fetched rather than picked fills, so the first one is used with
  /// nothing more asked.
  Future<void> adoptIfUnset(String providerId, String modelId) async {
    if (state.defaultProviderId != null) return;
    await _update((s) => _answerWith(s, providerId, modelId));
  }

  /// Where the device has its own model for the short asks (titles,
  /// suggestions, verdicts), those stay on it: [providerId] takes new chats
  /// alone. Otherwise they take [modelId], or the provider's suggestion where
  /// it has one.
  void _answerWith(AppSettings s, String providerId, [String? modelId]) {
    final choice = (providerId: providerId, modelId: modelId);
    assignRole(s, defaultRole, choice);
    final shortAsks = _modelRoles.slots.where((slot) => slot.shortAsk);
    final device = _device;
    if (shortAsks.any((slot) => device.containsKey(slot.keys))) {
      for (final slot in shortAsks) {
        if (device[slot.keys] case final own?) slot.assign(s, own);
      }
      return;
    }
    final provider = s.llmProviders.firstWhereOrNull((p) => p.id == providerId);
    for (final slot in shortAsks) {
      if (modelId != null || (provider != null && slot.suggestedBy(provider))) {
        slot.assign(s, choice);
      }
    }
  }

  /// What the role held at [keys] would be had the app picked it itself.
  ModelChoice roleDefault(ModelRoleKeys keys) =>
      _modelRoles.defaultOf(state, _modelRoles.slotOf(keys), device: _device);

  /// The endpoints the agent can call, written as given. The model list is
  /// rebuilt from them, so it is invalidated here rather than left showing
  /// the old one. Bulk and removal writes: no adoption. A provider removed
  /// here takes its stored key with it — nothing else would ever delete it,
  /// and an entry nobody names is a secret kept for no one. A CLI's takes
  /// its folders, the account signed in there, for the same reason.
  ///
  /// [replacedBy] is a removed id to the kept one standing in for it, which
  /// a sync gives where two shared a name: what named the removed one names
  /// the other.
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
      if (provider.api.isCli) await cliProgramOf(programs, provider).forget();
    }
    final gone = {for (final p in removed) p.id};
    await _update((s) {
      s.llmProviders = List.unmodifiable(providers);
      if (replacedBy.isNotEmpty) {
        s.providerAliases = {...s.providerAliases, ...replacedBy};
      }
      for (final role in _modelRoles.slots) {
        final choice = role.of(s);
        if (replacedBy[choice.providerId] case final standIn?) {
          role.assign(s, (providerId: standIn, modelId: choice.modelId));
        }
      }
      _modelRoles.keep(s, gone: gone, device: _device);
    });
    ref.invalidate(availableModelsProvider);
  }

  /// Moves a setting off a model its provider no longer lists, as the
  /// catalog changes.
  Future<void> _keepModelsListed() async {
    final listed = _listed(state);
    bool keep(AppSettings s) =>
        _modelRoles.keep(s, listed: listed, device: _device);
    if (listed.isNotEmpty && keep(state.copy())) await _update(keep);
  }

  /// The whole of what each provider offers, for those that list from
  /// models.dev: an endpoint's own list may name only what is loaded. None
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

  /// Sets [setting] to [value], or clears it: what a settings controller
  /// writes, where no setter of its own has more to do.
  Future<void> put<T extends Object>(Setting<T> setting, T? value) =>
      _update((s) => s.doc.set(setting, value));

  /// Sets each of [values] in one write.
  Future<void> putAll(Map<Setting, Object?> values) =>
      _update((s) => s.doc.setAll(values));

  /// Change a copy and publish it: the notifier compares by identity, so
  /// editing in place would save the file and update nothing on screen.
  /// [_update] for a writer outside the UI — the customization tools — so
  /// what it writes lands in the state this process holds.
  Future<void> edit(void Function(AppSettings) change) => _update(change);

  Future<void> _update(void Function(AppSettings) change) {
    final next = state.copy();
    change(next);
    return commit(next);
  }

  /// Publishes [next] and saves it: every write ends here.
  @protected
  Future<void> commit(AppSettings next) async {
    state = next;
    await next.save(_config);
  }
}

/// The roles a device's own small model answers where it has one.
const List<ModelRoleKeys> _shortAskRoles = [
  titleRole,
  suggestRole,
  classifierRole,
];

/// Every setting that names a model, with what a provider suggests for it. A
/// new provider fills each one still unset that it suggests a model for, so
/// a role is off only where no provider suggests one.
final _modelRoles = ModelRoleKeeper([
  const ModelSlot(defaultRole, suggested: LlmProviderConfig.chatDefaultOf),
  for (final role in _shortAskRoles)
    ModelSlot(
      role,
      suggested: LlmProviderConfig.lightDefaultOf,
      shortAsk: true,
    ),
  const ModelSlot(memoryRole, suggested: LlmProviderConfig.lightDefaultOf),
  ModelSlot(imageRole, suggested: (config) => providerOf(config).imageModel),
  _voiceRecognitionSlot,
  _voiceSpeechSlot,
  const ModelSlot(
    (
      provider: SettingKeys.voiceLiveProviderId,
      model: SettingKeys.voiceLiveModelId,
    ),
    suggested: suggestedLive,
    listed: false,
  ),
  const ModelSlot((
    provider: SettingKeys.voiceTalkerProviderId,
    model: SettingKeys.voiceTalkerModelId,
  ), suggested: LlmProviderConfig.lightDefaultOf),
]);

final appSettingsProvider = NotifierProvider<AppSettingsNotifier, AppSettings>(
  AppSettingsNotifier.new,
);

/// Whether Settings draws the advanced settings at their defaults too.
final showAdvancedProvider = Provider<bool>(
  (ref) => ref.watch(appSettingsProvider.select((s) => s.showAdvanced)),
);

/// Whether the start page names the library's commands and agents as chips.
/// A `select` on the field rather than the settings object, so an unrelated
/// write does not rebuild the screen: `AppSettings` has no
/// equality, so its notifier publishes a new instance for every save.
final showCommandChipsProvider = Provider<bool>(
  (ref) => ref.watch(appSettingsProvider.select((s) => s.showCommandChips)),
);

/// The provider API keys and the TURN password. Overridden in `main` with the
/// one built over the platform's secret store; faked in tests over a
/// `FakeSecretStore`.
final appSecretsProvider = Provider<AppSecrets>(
  (ref) => throw UnimplementedError(),
);

typedef KeyCheck =
    Future<bool> Function(LlmProviderConfig config, String apiKey);

/// Whether a provider accepts a key, asked of the provider itself. Throws where
/// it could not be asked.
/// The programs that can answer in a model's place, as the welcome tour and
/// first-run setup install and sign them in: the presets, unless a test
/// stands in fakes that run nothing.
final cliProgramsProvider = Provider<List<CliProvider>>(
  (ref) => cliProviderPresets,
);

/// The program [config] runs, read for that entry: [programs]' for its API,
/// its folders named by the entry's id.
CliProvider cliProgramOf(
  List<CliProvider> programs,
  LlmProviderConfig config,
) => programs.firstWhere((c) => c.config.api == config.api).withConfig(config);

final keyCheckProvider = Provider<KeyCheck>(
  (ref) =>
      (config, apiKey) => providerOf(config).checkKey(apiKey),
);

/// How much of each allowance the configured provider [id] has spent, where
/// it says. Asked again when the Providers section comes back to it a minute
/// or more after it last asked, and not before, so moving between settings
/// categories does not spend Ollama's ten balance requests a minute.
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

/// One of the hub's `ValueNotifier`s, watchable. The subclasses below name
/// which notifier and nothing else, which is also what lets a test override
/// one without a hub to read.
abstract class HubValue<T> extends Notifier<T> with ListenableValue<T> {
  ValueListenable<T> of(SyncHub hub);

  @override
  T build() => bridge(of(ref.watch(syncHubProvider)));
}

/// The Remotes half of the sidebar: every mirrored chat with who owns it and
/// whether the connection to them is up.
///
/// Deliberately separate from [chatListProvider], which reads the local
/// store and stays sync-unaware: two sources of truth, never merged.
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

/// Every device this one has paired with, online or not. One list rather than
/// the registry for membership and the hub for status: a device paired while
/// the Sync page was open landed in the hub and not in the registry read the
/// page was still holding, so it did not appear until the page was left and
/// come back to.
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

/// A paired device's project while something is showing it, and only then:
/// the follow goes with the last watcher, and what was read with it. Null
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

/// Read once in `main` for its effect: it listens to the backend from the
/// moment it exists, and nothing ever asks it anything. A provider so that its
/// lifetime is the container's and `dispose` has a caller.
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

/// The wait before each automatic retry round of a turn. A provider so a test
/// can hold a round or let it go at once, a real backoff being a bet on the
/// clock.
final retryBackoffProvider = Provider<Backoff>((ref) => exponentialBackoff);

/// Whether the app is out of the user's sight, which a turn's tail reads from
/// outside the widget tree. An `AppLifecycleListener` writes it from the app
/// root.
final appHiddenProvider = NotifierProvider<AppHidden, bool>(AppHidden.new);

class AppHidden extends Notifier<bool> {
  @override
  bool build() => false;

  void set(bool hidden) => state = hidden;
}

/// How many times the app has come back to the front, written beside
/// [appHiddenProvider]: what a reading the user may have changed in the
/// system's settings meanwhile watches, to be asked again.
final appResumesProvider = NotifierProvider<AppResumes, int>(AppResumes.new);

class AppResumes extends Notifier<int> {
  @override
  int build() => 0;

  void resumed() => state++;
}

/// The app's clock, read as "now" by whatever needs a swappable time. The
/// system clock in production; tests override it with [Clock.fixed] so a
/// feature that judges dates against "now" — the reminder feature today — is
/// not judged against the wall clock the suite happens to run on.
final clockProvider = Provider<Clock>((ref) => const Clock());

/// The user's triggers, seeded from disk before the container exists and
/// written through on every change — the same bargain [InstalledRootfs] makes.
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

  /// Add with its alarm request code assigned: the one place codes are handed
  /// out, so they stay unique for the trigger's life.
  Future<void> add(Trigger trigger) =>
      write([...state, trigger.copyWith(requestCode: nextRequestCode(state))]);

  Future<void> remove(String id) => write([
    for (final t in state)
      if (t.id != id) t,
  ]);

  /// A trigger the tools registered for [chatId], which is its target. The
  /// reload the list change causes puts it under watch the moment it lands.
  ///
  /// A timer is anchored here, where the clock is: the parse carried a
  /// placeholder, and re-anchoring is what makes a countdown thirty seconds
  /// from *this* rather than from somebody else's midnight.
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

/// The file kind's path resolution — `resolveWorkspacePath` over the pair
/// of workspaces the turn's own file tools would resolve against: the
/// same `sharedWorkspace` rule, the same guest translation (a path the
/// model fed back from inside a guest watches on the host where the guest
/// keeps it), the same `~`. A trigger registered by a tool names its own
/// chat, whose workspace exists — the turn ran there; one the user set has
/// no chat, and its relative base is the project's workspace, the directory
/// a chat of its own would share. There are no arguments of the resolver's
/// own to get wrong — everything it passes is what the read tool would be
/// passed, which is the parity the tool schema promises.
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

/// Puts a chat on screen for [chatIntentsProvider]. Overridden in `main`,
/// which binds the UI's.
final chatPresenterProvider = Provider<ChatPresenter>(
  (ref) => throw UnimplementedError(),
);

/// A turn's state, and its stop, from outside its page. Overridden in `main`,
/// which binds the controllers'.
final turnControlProvider = Provider<TurnControl>(
  (ref) => throw UnimplementedError(),
);

/// The writes behind a chat's row menu. Overridden in `main`, which binds
/// the UI's.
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
    isSetUp: (project) => ref.read(setupCompleteProvider(project)),
    onListChanged: () => ref.invalidate(chatListProvider),
  ),
);

/// Started once beside the sweep timer. It listens to the list from here, so
/// an edit anywhere rebuilds every kind's watch without the editor having to
/// know the kinds exist. The registry — the kinds that exist, in the order
/// they answer the source picker — is built here rather than held as a
/// constant, because each kind takes its port.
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
      onListChanged: (_) => ref.invalidate(chatListProvider),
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
    () => ref.read(appSettingsProvider),
    ref.watch(appConfigProvider),
    // The library is resolved per project at compose time: the message is
    // composed against the project's library, not an app-wide one — see
    // "Skills and agents" in `packages/entoli_core/lib/model/AGENTS.md`. Read fresh each time
    // rather than captured, so a reload reaches the next message.
    libraryFor: (project) => ref.read(promptLibraryProvider(project)),
    projectFolders: (project) => shell.projectFolders(project: project),
  );
  // A rebuilt repository reads sm.json afresh: this one's presses first.
  ref.onDispose(() => unawaited(repo.cards.save()));
  // A phone kills a hidden app without asking, inside the idle save's delay.
  ref.listen(appHiddenProvider, (_, hidden) {
    if (hidden) unawaited(repo.cards.save());
  });
  return repo;
});

/// The sidebar's list: the chats on disk, in every project — each says which
/// one it is in. A new chat joins when its first message is saved, and whoever
/// changes what the list shows invalidates it.
final chatListProvider = FutureProvider<List<ChatState>>(
  (ref) => ref.watch(chatRepositoryProvider).listChats(),
);

/// Keeps the sidebar's list in step with local deletions. The widget that
/// asked for a delete invalidates [chatListProvider] too, but its ref may be
/// gone by the time the await returns; this listens to the repo's `Deleted`
/// event so the row pointing at a chat whose data is gone cannot stay up. Read
/// once at startup to keep the subscription alive for the app's lifetime.
final chatDeletionRefreshProvider = Provider<void>((ref) {
  final repo = ref.watch(chatRepositoryProvider);
  final sub = repo.changes.listen((event) {
    if (event is Deleted) ref.invalidate(chatListProvider);
  });
  ref.onDispose(sub.cancel);
});

/// The projects that exist, for the sidebar's switcher. The default project is
/// not in it: it is null, and it is always there.
final projectListProvider = FutureProvider(
  (ref) => ref.watch(chatRepositoryProvider).listProjects(),
);

/// Whether a models.dev catalog is on hand: fetched this session, or cached
/// on disk for the launch to read. Without one the setup screen fetches it.
final modelCatalogFetchedProvider = Provider<bool>((ref) {
  void changed() => ref.invalidateSelf();
  ModelCatalog.notifier.addListener(changed);
  ref.onDispose(() => ModelCatalog.notifier.removeListener(changed));
  return ref.watch(modelCatalogRefresherProvider).hasCatalog;
});

/// What models.dev is fetched through, a client per fetch. Faked in tests,
/// so none reaches it.
final modelsDevClientProvider = Provider<http.Client Function()>(
  (ref) => tlsClient,
);

/// What keeps models.dev's catalog fresh, started once by `main`. The first
/// provider added fetches a stale one.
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

/// Asked again when models.dev's catalog arrives, since a provider with no
/// models endpoint lists from it, and when an on-device model is downloaded or
/// deleted, since the on-device provider lists what is on disk.
final availableModelsProvider = FutureProvider<List<ModelOption>>((ref) {
  void catalogChanged() => ref.invalidateSelf();
  ModelCatalog.notifier.addListener(catalogChanged);
  ref.onDispose(() => ModelCatalog.notifier.removeListener(catalogChanged));
  ref.watch(installedLocalModelsProvider);
  return ref.watch(agentBackendProvider).models();
});

/// The window [chatId]'s model runs in: the chat's own choice, else the app
/// default, as the catalog knows it — held to the settings' Total Context,
/// which is the most any chat is let grow to and also the guess where the
/// catalog does not know the model. A ceiling rather than only a fallback
/// because a share of a million-token window is a context no model reads
/// well; the auto-compact threshold and the context page read this, while
/// the summarizer keeps the model's own window for how much it can read. Read
/// from the chat's meta, so it is there before any turn, and computed again
/// when the meta, the settings or the catalog change.
final contextWindowProvider = FutureProvider.autoDispose.family<int, String>((
  ref,
  chatId,
) async {
  final repo = ref.watch(chatRepositoryProvider);
  // Rebuilt for Total Context, which the window is held to.
  ref.watch(appSettingsProvider);
  final sub = repo.changes.listen((event) {
    if (event is MetaChanged && event.chatId == chatId) ref.invalidateSelf();
  });
  void catalogChanged() => ref.invalidateSelf();
  ModelCatalog.notifier.addListener(catalogChanged);
  ref.onDispose(() {
    sub.cancel();
    ModelCatalog.notifier.removeListener(catalogChanged);
  });
  return repo.contextWindowOf(chatId);
});

/// The same models in the one order every picker lists them in. Sorted here
/// rather than in `build`, since an endpoint that offers hundreds is sorted
/// again on every keystroke that rebuilds a settings page.
final sortedModelsProvider = FutureProvider<List<ModelOption>>((ref) async {
  String name(ModelOption m) => (m.label ?? m.modelId).toLowerCase();
  final models = [...await ref.watch(availableModelsProvider.future)];
  return models..sort((a, b) => name(a).compareTo(name(b)));
});

/// An agent's face — its photo or its Bot Avatar — or null where it has
/// neither. Named like the `.md` — `<agents dir>/<name>.png` and
/// `<name>.avatar.json` — and resolved over the same tier walk
/// the library answers mentions with, so a project's own picture wins over
/// an inherited one. Auto-disposed: held, an
/// avatar on every row would keep every agent's file in memory. It watches
/// the project's library, so every write that reloads the library — every
/// one that touches an agent does — re-reads the face with it.
final agentPictureProvider = FutureProvider.autoDispose
    .family<AgentFace?, ({String? project, String name})>((ref, key) async {
      ref.watch(promptLibraryProvider(key.project));
      final config = ref.watch(appConfigProvider);
      return readAgentPicture(
        config,
        key.name,
        promptTiers(project: key.project, config: config),
      );
    });

/// The Bot Avatars the app ships, read once from the bundle.
final botAvatarPresetsProvider = FutureProvider<List<BotAvatarSpec>>(
  (ref) => loadBotAvatarPresets(rootBundle),
);

/// The Bot Avatar definitions the user imported, offered in the avatar
/// editor beside the presets. Removing one takes away nothing an agent
/// wears: an agent's spec carries its own copy of the definition.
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

/// A project's own settings, loaded off `project.json`. Null is the default
/// project, which lives in the data directory. The project name is the
/// constructor argument, the way [ChatController] takes a chat id.
final projectSettingsProvider =
    NotifierProvider.family<ProjectSettingsNotifier, ProjectSettings, String?>(
      ProjectSettingsNotifier.new,
    );

/// A paired device's project's settings, written there. Until it answers,
/// the defaults; a page waits on `Project.loaded` rather than draw them.
final remoteProjectSettingsProvider = NotifierProvider.autoDispose
    .family<ProjectSettingsNotifier, ProjectSettings, ProjectRef>(
      RemoteProjectSettingsNotifier.new,
    );

/// Whether Omada runs in [project]: the one rule [omadaFor] resolves — a
/// built-in's spec, a user project's toggle, the default project false —
/// read the way the UI reads it, so a toggle landing re-renders each of
/// these surfaces.
final omadaOnProvider = Provider.family<bool, String?>((ref, project) {
  return omadaFor(
    project,
    projectOmada: ref.watch(
      projectSettingsProvider(project).select((s) => s.omada),
    ),
  );
});

/// What the new-chat screen asks over [project]'s badge: the project's own
/// description where it set one, a built-in's shipped question, or the
/// app-wide default — or nothing, where the project set an empty one. The
/// read the screen makes, so an edit landing re-sweeps the headline. Null
/// and empty mean the same thing here — nothing to ask — so the answer is
/// the one string the sweep takes.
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

class ProjectSettingsNotifier extends Notifier<ProjectSettings> {
  ProjectSettingsNotifier(this.project);

  final String? project;
  late AppConfig _config;

  @override
  ProjectSettings build() {
    _config = ref.watch(appConfigProvider);
    return ProjectSettings.load(_config, project: project);
  }

  /// Sets [setting] to [value] here, or clears it to inherit.
  Future<void> put<T extends Object>(Setting<T> setting, T? value) =>
      _update((s) => s.doc.set(setting, value));

  /// Sets each of [values] here in one write.
  Future<void> putAll(Map<Setting, Object?> values) =>
      _update((s) => s.doc.setAll(values));

  /// Which auto-memory store this project's chats use.
  Future<void> setMemory(Tristate value) => _update((s) => s.memory = value);

  /// Whether this project's chats can carry several agents in one round.
  Future<void> setOmada(bool value) => _update((s) => s.omada = value);

  /// The project's default for how its rounds run. Null is sequential.
  Future<void> setOmadaOrdering(OmadaOrdering? value) =>
      _update((s) => s.omadaOrdering = value);

  /// How many handoff generations a round may run here. Null means the app
  /// default stands.
  Future<void> setOmadaMaxGenerations(int? value) =>
      _update((s) => s.omadaMaxGenerations = value);

  /// How many model calls a direct turn may make here. Null means the app
  /// default stands.
  Future<void> setTurnMaxSteps(int? value) =>
      _update((s) => s.turnMaxSteps = value);

  /// How this project's turns are worded, and whether they number the web
  /// pages they used. Null means the app default stands. One write: the
  /// profile page saves both at once, and two writes of the one
  /// `project.json` would supersede each other.
  Future<void> setReplyStyle({Tone? tone, bool? citations}) => _update(
    (s) => s
      ..tone = tone
      ..citations = citations,
  );

  /// The project's own command variables. Null means none, and the app-level
  /// ones stand alone.
  Future<void> setEnvironment(Map<String, String>? environment) =>
      _update((s) => s.environment = environment);

  /// The machine directories this project's commands may write to, beside
  /// the workspace the sandbox grants.
  Future<void> setWritableDirs(List<String> value) =>
      _update((s) => s.writableDirs = value);

  /// The folder this project's work is in. Null clears it.
  Future<void> setProjectFolder(String? value) =>
      _update((s) => s.projectFolder = value);

  /// Whether this project's commands run under Landlock. Null inherits the
  /// app default.
  Future<void> setProjectSandbox(bool? value) =>
      _update((s) => s.sandbox = value);

  /// What the new-chat screen asks over this project's badge. Null is the
  /// app default; empty is the screen asking nothing.
  Future<void> setDescription(String? value) =>
      _update((s) => s.description = value);

  /// Override the app-level temporary-chat TTL for this project. Null means
  /// inherit the app default. Re-anchors the project's chats to now so the
  /// badges appear immediately.
  Future<void> setTempChatTtl(TempChatTtl? ttl) async {
    await _update((s) => s.tempChatTtl = ttl);
    await reanchor();
  }

  /// The whole of it at once, as a paired device sends it. A TTL change
  /// re-anchors the way [setTempChatTtl] does.
  Future<void> replace(ProjectSettings next) async {
    final ttlChanged = next.tempChatTtl != state.tempChatTtl;
    await commit(next.copy());
    if (ttlChanged) await reanchor();
  }

  /// Re-anchors the project's chats to a TTL just set.
  @protected
  Future<void> reanchor() async {
    await ref.read(chatRepositoryProvider).reanchorProjectTtl(project);
    ref.invalidate(chatListProvider);
  }

  Future<void> _update(void Function(ProjectSettings) change) {
    final next = state.copy();
    change(next);
    return commit(next);
  }

  /// Publishes [next] and saves it: every write ends here.
  @protected
  Future<void> commit(ProjectSettings next) async {
    state = next;
    await ref.read(chatRepositoryProvider).saveProjectSettings(project, next);
  }
}

/// The same setters over a paired device's project: each change is sent there
/// and lands back as what the device wrote.
class RemoteProjectSettingsNotifier extends ProjectSettingsNotifier {
  RemoteProjectSettingsNotifier(this.at) : super(at.project);

  final ProjectRef at;

  @override
  ProjectSettings build() =>
      ref.watch(remoteProjectProvider(at))?.settings.copy() ??
      ProjectSettings();

  // The home device re-anchors its own chats.
  @override
  Future<void> reanchor() async {}

  @override
  Future<void> commit(ProjectSettings next) async {
    state = next;
    // Refused or unanswered: back to what the device last said.
    if (!await ref.read(syncHubProvider).writeRemoteProject(at, next) &&
        ref.mounted) {
      state = ref.read(remoteProjectProvider(at))?.settings.copy() ?? state;
    }
  }
}

/// The one adapter the tools' registry rides over: the provider notifier,
/// so a registration lands in the list this process watches and is armed by
/// the manager's own reload.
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
