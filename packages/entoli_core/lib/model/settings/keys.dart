import "../agent_browser.dart"
    show BrowserApproval, BrowserIdle, BrowserUploadPolicy;
import "../app_theme.dart";
import "../assistant_view.dart";
import "../editor_preferences.dart";
import "../l10n/app_language.dart";
import "../llm_provider.dart";
import "../local_llm.dart" show maxLocalModelsAllowed;
import "../local_model.dart" show localProviderId;
import "../mcp_server_config.dart";
import "../model_capability.dart" show ModelRef;
import "../model_options.dart";
import "../omada_ordering.dart";
import "../permission.dart";
import "../profile.dart";
import "../voice_style.dart";
import "../temp_chat_ttl.dart";
import "../tone.dart";
import "../tristate.dart";
import "setting.dart";
import "settings_merge.dart"
    show SyncedKinds, SyncedMcpServers, SyncedProfile, SyncedProviders;

// A name this build does not know asks, the cautious answer.
ApproveMode? _decodeApproveMode(Object? raw) => raw is String
    ? ApproveMode.values.asNameMap()[raw] ?? ApproveMode.ask
    : null;
Object _encodeEnum(Enum value) => value.name;

List<LlmProviderConfig>? _decodeProviders(Object? raw) => raw is List
    ? [for (final entry in raw) ?LlmProviderConfig.fromJson(entry)]
    : null;
Object _encodeProviders(List<LlmProviderConfig> value) => [
  for (final provider in value) provider.toJson(),
];
bool _noProviders(List<LlmProviderConfig> value) => value.isEmpty;

Profile? _decodeProfile(Object? raw) {
  final profile = Profile.fromJson(raw);
  return profile == null || profile.isEmpty ? null : profile;
}

Object _encodeProfile(Profile value) => value.toJson();
bool _emptyProfile(Profile value) => value.isEmpty;

List<PermissionRule>? _decodeRules(Object? raw) =>
    raw is List ? permissionRulesFromJson(raw) : null;
Object _encodeRules(List<PermissionRule> value) => permissionRulesToJson(value);
bool _noRules(List<PermissionRule> value) => value.isEmpty;

const _approveModeCodec = JsonCodec<ApproveMode>(
  _decodeApproveMode,
  _encodeEnum,
);
const _providersCodec = JsonCodec<List<LlmProviderConfig>>(
  _decodeProviders,
  _encodeProviders,
  empty: _noProviders,
);
const _profileCodec = JsonCodec<Profile>(
  _decodeProfile,
  _encodeProfile,
  empty: _emptyProfile,
);
const _rulesCodec = JsonCodec<List<PermissionRule>>(
  _decodeRules,
  _encodeRules,
  empty: _noRules,
);

/// [LlmProviderConfig]s as another device reads them: one merge item each
/// ([SyncedProviders.itemOf]), without what of it names this machine — the
/// id, a CLI's program and its environment — which [here] keeps where this
/// machine has that provider. The wire's items and the merge's are one shape.
class SynchronizedProviders extends SettingPortable<List<LlmProviderConfig>> {
  const SynchronizedProviders();

  @override
  Object? encode(List<LlmProviderConfig> value) => {
    for (final provider in value)
      SyncedProviders.itemOf(provider.id): provider.toPortableJson(),
  };

  @override
  List<LlmProviderConfig>? decode(
    Object? raw, {
    List<LlmProviderConfig>? here,
  }) {
    if (raw is! Map) return null;
    final held = {
      for (final provider in here ?? const <LlmProviderConfig>[])
        provider.id: provider,
    };
    return [
      for (final MapEntry(:key, :value) in raw.entries)
        if (key is String && value is Map)
          if (SyncedProviders.idOf(key) case final id?)
            ?LlmProviderConfig.fromPortable(
              id,
              Map<String, dynamic>.from(value),
              here: held[id],
            ),
    ];
  }
}

EditorPreferences? _decodeEditor(Object? raw) =>
    raw is Map<String, Object?> ? EditorPreferences.fromJson(raw) : null;

Object? _encodeEditor(EditorPreferences value) => value.toJson();

/// The levels an advanced setting is hidden at: see [Setting.advancedAt].
const _advancedInApp = {SettingScope.app};
const _advancedInAppAndProject = {SettingScope.app, SettingScope.project};

/// Every value the settings documents hold, by the key it is kept under.
/// One declaration per key: a level that may set it is in its [Setting.scopes],
/// and the app's level answers for the rest.
abstract final class SettingKeys {
  /// The default when nothing is set: five carry-ons per failure. A named
  /// constant so the settings page's switch — which turns the feature on at
  /// the default — and the load and save answers are one number.
  static const defaultTurnRetries = 5;

  /// The most megabytes a chat may come to, files and all, and still be kept
  /// by a device it does not tell to. Nothing a user sets.
  static const keepOfflineMaxMegabytes = 50;
  static const keepOfflineMaxBytes = keepOfflineMaxMegabytes * 1024 * 1024;

  /// The most the setting may say, and the slider's top.
  static const maxTurnRetries = 10;

  /// The default and the stops of the max-generations slider. Ten waves of
  /// agent-to-agent work before the round stops for the user.
  static const defaultOmadaMaxGenerations = 10;

  static const omadaGenerationStops = [5, 10, 20, 40, 60, 80, 100];

  /// The stop that removes the step limit: the turn runs until the model
  /// stops.
  static const turnMaxStepsOff = 0;

  /// The stops of the max-steps slider, and the backend default an unset
  /// setting runs under.
  static const turnStepStops = [20, 40, 60, 80, 100, 150, turnMaxStepsOff];

  static const defaultTurnMaxSteps = 80;

  /// Auto-compact's defaults: on, at ninety percent — the share of the 400k
  /// Total Context a chat is let grow to before it is summarized.
  static const defaultAutoCompact = true;

  static const defaultAutoCompactPercent = 90;

  static const autoCompactPercentStops = [60, 70, 80, 90];

  /// How many tokens of the user's own recent messages a summary keeps word
  /// for word above itself, as Codex does: the messages most likely to come
  /// back re-worded by a summary.
  static const defaultUserTailTokens = 20000;

  static const maxUserTailTokens = 1000000;

  /// How many of the newest tool results are sent whole once
  /// [elideToolResults] is on: the rest are replaced by a note that says so.
  /// Zero elides every one of them.
  static const defaultElideToolResultsKeep = 3;

  static const maxElideToolResultsKeep = 50;

  /// How many layers of sub-agents may run below a chat, as Claude Code's
  /// `CLAUDE_CODE_MAX_SUBAGENT_SPAWN_DEPTH`: 1 is a chat's own and no more.
  static const defaultSubAgentMaxDepth = 3;

  static const subAgentDepthStops = [1, 2, 3, 4, 5];

  /// The most context a chat is let grow to unless the user sets one, and the
  /// window a model the catalog does not know is given.
  static const defaultTotalContext = 400000;

  /// The bounds Total Context is clamped to, at load and at the settings
  /// row's save — two sites that must agree, named once.
  static const minTotalContext = 1024;

  static const maxTotalContext = 1000000000;

  /// The reply length a model with no known limit gets, and the cap's
  /// starting point.
  static const defaultResponseLength = 8192;

  /// The bounds Maximum response length is clamped to, at load and at the
  /// settings row's save.
  static const minResponseLength = 1024;

  static const maxResponseLength = 1000000;

  /// The default when nothing is set: on, at ten prefixes. A named constant so
  /// the UI's "Default (10)" label and the provider's effective count are one
  /// number.
  static const defaultKvCachePrompts = 10;

  /// Settings that only mean something together: two devices' changes are
  /// merged as one, the later change to any of them taking all of them — a
  /// chat's model and the provider that serves it.
  static const groups = <List<Setting>>[
    [model, provider],
  ];

  /// Every declaration, for what reads the schema by key: the sync layer
  /// needs each key's policy and the settings pages each level's.
  static const all = <Setting>[
    defaultModelId,
    defaultProviderId,
    titleModelId,
    titleProviderId,
    suggestModelId,
    suggestProviderId,
    suggestCount,
    classifierModelId,
    classifierProviderId,
    imageModelId,
    imageProviderId,
    imageQuality,
    reasoningEffort,
    favouriteModels,
    instructionImports,
    nestedInstructions,
    instructionExcludes,
    backupProviderKeys,
    backupMcpSecrets,
    mcpServers,
    mcpServersOff,
    syncMcpServers,
    autoMemory,
    memoryModelId,
    memoryProviderId,
    memoryRecall,
    memoryExtraction,
    memoryAgentTool,
    providerAliases,
    environment,
    approveMode,
    llmProviders,
    profile,
    tone,
    citations,
    madeUsingEntoli,
    appTheme,
    language,
    showCommandChips,
    showChapterRailButton,
    combinedProjectView,
    editor,
    tempChatTtl,
    voiceRecognitionModelId,
    voiceSpeechModelId,
    voiceSpeaker,
    voiceRecognitionProviderId,
    voiceSpeechProviderId,
    voiceSpeechVoice,
    voiceStyle,
    voiceTalkerProviderId,
    voiceTalkerModelId,
    voiceLiveProviderId,
    voiceLiveModelId,
    voiceLiveVoice,
    voiceLanguage,
    voiceStartsMuted,
    assistantProject,
    assistantView,
    rootfsId,
    maxLocalModels,
    localModelDevice,
    localModelContext,
    localModelPrefill,
    localModelThreads,
    localModelKvCachePrompts,
    deviceName,
    syncRelayUrl,
    syncAutoConnect,
    icloudSync,
    syncKeepAlive,
    keepChatsOffline,
    turnUrl,
    turnUsername,
    turnRetries,
    omadaByDefault,
    omadaMaxGenerations,
    omadaOrdering,
    turnMaxSteps,
    subAgentMaxDepth,
    autoCompact,
    autoCompactPercent,
    totalContext,
    userTailTokens,
    elideToolResults,
    elideToolResultsKeep,
    capResponseLength,
    responseLength,
    licenceAccepted,
    providerSet,
    autoUpdate,
    updateIndicators,
    showAdvanced,
    agentBrowser,
    agentBrowserVisible,
    agentBrowserIdle,
    agentBrowserApproval,
    agentBrowserUploads,
    memory,
    omada,
    description,
    permissions,
    writableDirs,
    projectFolder,
    sandbox,
    sandboxTemps,
    sandboxCaches,
    sandboxToolchains,
    sandboxGit,
    model,
    provider,
    memoryOff,
    keepOffline,
    headless,
  ];

  /// Every declaration by the key it is kept under.
  static final Map<String, Setting> byKey = {
    for (final setting in all) setting.key: setting,
  };

  /// The kinds the declarations merge by, each once: what a merge splits each
  /// item's fields into and settles.
  static final mergeKinds = SyncedKinds({
    for (final setting in all) setting.merge,
  });

  /// The declarations merged an item at a time, each carried by the app's own
  /// codec for it (`SyncedNodes`) under the key the declaration names.
  static final itemMerged = [
    for (final setting in all)
      if (setting.merge.perItem) setting,
  ];

  static const defaultModelId = Setting<String>(
    "defaultModelId",
    StringCodec(),
    reach: SettingReach.everyDevice,
  );

  static const defaultProviderId = Setting<String>(
    "defaultProviderId",
    StringCodec(),
    reach: SettingReach.everyDevice,
  );

  /// What names a chat after its first message. Off, a chat keeps the name it
  /// was made with. As for every model setting at the app's level, nothing
  /// here is Automatic and Off is `modelOff`.
  static const titleModelId = Setting<String>(
    "titleModelId",
    StringCodec(),
    reach: SettingReach.everyDevice,
    advancedAt: _advancedInApp,
  );

  static const titleProviderId = Setting<String>(
    "titleProviderId",
    StringCodec(),
    reach: SettingReach.everyDevice,
  );

  /// What suggests the replies a user might send next, under an answer.
  static const suggestModelId = Setting<String>(
    "suggestModelId",
    StringCodec(),
    reach: SettingReach.everyDevice,
  );

  static const suggestProviderId = Setting<String>(
    "suggestProviderId",
    StringCodec(),
    reach: SettingReach.everyDevice,
  );

  static const suggestCount = DefaultedSetting<int>(
    "suggestCount",
    IntCodec(min: 1, max: 5),
    reach: SettingReach.everyDevice,
    fallback: 3,
    advancedAt: _advancedInApp,
  );

  static const suggestCountStops = [1, 2, 3, 4, 5];

  /// What classifies a command as safe enough to run without asking, when
  /// [approveMode] is [ApproveMode.auto]. Off, auto mode falls back to asking
  /// for every command.
  static const classifierModelId = Setting<String>(
    "classifierModelId",
    StringCodec(),
    reach: SettingReach.everyDevice,
    advancedAt: _advancedInApp,
  );

  static const classifierProviderId = Setting<String>(
    "classifierProviderId",
    StringCodec(),
    reach: SettingReach.everyDevice,
  );

  /// What answers `image_generation`, and whether the agent is offered it at
  /// all.
  static const imageModelId = Setting<String>(
    "imageModelId",
    StringCodec(),
    reach: SettingReach.everyDevice,
  );

  static const imageProviderId = Setting<String>(
    "imageProviderId",
    StringCodec(),
    reach: SettingReach.everyDevice,
  );

  static const imageQuality = DefaultedSetting<ImageQuality>(
    "imageQuality",
    EnumCodec(ImageQuality.values),
    reach: SettingReach.everyDevice,
    fallback: ImageQuality.auto,
    advancedAt: _advancedInApp,
  );

  /// How long the chat LLM thinks, where it is a model that reasons. Sent to
  /// no other: a model that does not reason may refuse the field.
  static const reasoningEffort = DefaultedSetting<ReasoningEffort>(
    "reasoningEffort",
    EnumCodec(ReasoningEffort.values),
    scopes: {SettingScope.app, SettingScope.chat},
    reach: SettingReach.everyDevice,
    fallback: ReasoningEffort.auto,
    advancedAt: _advancedInApp,
  );

  /// The models starred in a picker, in the order they were starred: what its
  /// Favourites section lists, for every role that can use one.
  static const favouriteModels = DefaultedSetting<List<ModelRef>>(
    "favouriteModels",
    ModelRefListCodec(),
    reach: SettingReach.everyDevice,
    fallback: <ModelRef>[],
  );

  /// Whether `@path` references inside an AGENTS.md pull in more files. The
  /// files themselves are read into every turn; this and [nestedInstructions]
  /// only reach further than the two of them.
  static const instructionImports = DefaultedSetting<bool>(
    "instructionImports",
    BoolCodec(),
    reach: SettingReach.everyDevice,
    fallback: true,
    advancedAt: _advancedInApp,
  );

  /// Whether reading a file pulls the AGENTS.md of each directory above it,
  /// up to the filesystem root, into the turn.
  static const nestedInstructions = DefaultedSetting<bool>(
    "nestedInstructions",
    BoolCodec(),
    reach: SettingReach.everyDevice,
    fallback: true,
    advancedAt: _advancedInApp,
  );

  /// Glob patterns that keep an AGENTS.md out of a turn: a file whose path
  /// one of them names is skipped, wherever the load meets it; empty skips
  /// nothing.
  static const instructionExcludes = DefaultedSetting<List<String>>(
    "instructionExcludes",
    StringListCodec(),
    reach: SettingReach.everyDevice,
    fallback: <String>[],
    advancedAt: _advancedInApp,
  );

  /// Whether an export carries the provider keys from the secret store, off
  /// by default: a backup is a file the user moves about, and a key in it is
  /// a key anyone holding it can spend.
  static const backupProviderKeys = DefaultedSetting<bool>(
    "backupProviderKeys",
    BoolCodec(),
    reach: SettingReach.everyDevice,
    fallback: false,
    advancedAt: _advancedInApp,
  );

  /// Whether an export carries the MCP servers' secrets — their headers,
  /// variables and sign-ins — off for the reason the provider keys are.
  static const backupMcpSecrets = DefaultedSetting<bool>(
    "backupMcpSecrets",
    BoolCodec(),
    reach: SettingReach.everyDevice,
    fallback: false,
    advancedAt: _advancedInApp,
  );

  /// The MCP servers the user added: the app's for every project, a
  /// project's for its own chats, where one replaces the app's of its name.
  /// Not layered as other settings are: a turn gets both levels' servers.
  static const mcpServers = DefaultedSetting<List<McpServerConfig>>(
    "mcpServers",
    JsonCodec(_mcpServersFrom, _mcpServersJson, empty: _noMcpServers),
    scopes: {SettingScope.app, SettingScope.project},
    reach: SettingReach.thisDevice,
    away: SettingAway.defaulted,
    publishWhile: SettingKeys.syncMcpServers,
    merge: SyncedMcpServers(),
    fallback: <McpServerConfig>[],
  );

  /// The ids of the app's MCP servers a project switched off for itself.
  static const mcpServersOff = Setting<List<String>>(
    "mcpServersOff",
    StringListCodec(),
    scopes: {SettingScope.project},
    reach: SettingReach.thisDevice,
    away: SettingAway.defaulted,
    publishWhile: SettingKeys.syncMcpServers,
  );

  /// Whether paired devices exchange the remote MCP servers, their headers
  /// with them. A sign-in stays each device's own.
  static const syncMcpServers = DefaultedSetting<bool>(
    "syncMcpServers",
    BoolCodec(),
    reach: SettingReach.thisDevice,
    sync: false,
    fallback: false,
  );

  /// Whether the auto-memory subsystem runs: a per-project store of markdown
  /// memories the agent reads, recalls and writes with a background model.
  /// On by default; extraction is inert beside it while nothing answers
  /// [memoryModelId].
  static const autoMemory = DefaultedSetting<bool>(
    "autoMemory",
    BoolCodec(),
    reach: SettingReach.everyDevice,
    fallback: true,
  );

  /// What writes memories in the background (extraction after a turn,
  /// consolidation between chats). Off, auto-memory stays read-only.
  static const memoryModelId = Setting<String>(
    "memoryModelId",
    StringCodec(),
    reach: SettingReach.everyDevice,
    advancedAt: _advancedInApp,
  );

  static const memoryProviderId = Setting<String>(
    "memoryProviderId",
    StringCodec(),
    reach: SettingReach.everyDevice,
  );

  /// Whether relevant memories are recalled into each turn. A sub-gate of
  /// [autoMemory], on by default: the store is read-only from the turn's point
  /// of view, so the cost is prompt size, capped.
  static const memoryRecall = DefaultedSetting<bool>(
    "memoryRecall",
    BoolCodec(),
    reach: SettingReach.everyDevice,
    fallback: true,
    advancedAt: _advancedInApp,
  );

  /// Whether a background model writes memories from a turn after it ends.
  /// A sub-gate of [autoMemory], on by default, inert beside it until
  /// [memoryModelId] is set.
  static const memoryExtraction = DefaultedSetting<bool>(
    "memoryExtraction",
    BoolCodec(),
    reach: SettingReach.everyDevice,
    fallback: true,
    advancedAt: _advancedInApp,
  );

  /// Whether the agent is offered the `memorySave` and `memorySearch` tools.
  /// A sub-gate of [autoMemory], on by default: a memory it decides to keep is
  /// one it judged worth keeping, rather than one a background pass guessed at.
  static const memoryAgentTool = DefaultedSetting<bool>(
    "memoryAgentTool",
    BoolCodec(),
    reach: SettingReach.everyDevice,
    fallback: true,
    advancedAt: _advancedInApp,
  );

  /// Provider ids a sync took out in favour of a same-named one, each to
  /// the id that took its place: what a chat that picked the old one runs
  /// on. This machine's, never synced.
  static const providerAliases = DefaultedSetting<Map<String, String>>(
    "providerAliases",
    StringMapCodec(),
    reach: SettingReach.thisDevice,
    sync: false,
    fallback: <String, String>{},
  );

  /// Environment variables the agent's commands run under, and that a provider
  /// may name instead of holding its key. Held here rather than in the shell
  /// because the settings page edits them.
  static const environment = DefaultedSetting<Map<String, String>>(
    "environment",
    StringMapCodec(),
    scopes: {SettingScope.app, SettingScope.project},
    reach: SettingReach.thisDevice,
    sync: false,
    away: SettingAway.defaulted,
    fallback: <String, String>{},
    advancedAt: _advancedInApp,
  );

  /// How the agent handles a command before it runs. A chat can override it.
  /// Default [ApproveMode.auto].
  static const approveMode = DefaultedSetting<ApproveMode>(
    "approveMode",
    _approveModeCodec,
    scopes: {SettingScope.app, SettingScope.chat},
    reach: SettingReach.thisDevice,
    away: SettingAway.defaulted,
    fallback: ApproveMode.auto,
    advancedAt: _advancedInApp,
  );

  /// The endpoints the agent can call. Empty until the user adds one, which is
  /// why the first thing settings offers is a list of presets.
  static const llmProviders = DefaultedSetting<List<LlmProviderConfig>>(
    "llmProviders",
    _providersCodec,
    reach: SettingReach.everyDevice,
    merge: SyncedProviders(),
    portable: SynchronizedProviders(),
    fallback: <LlmProviderConfig>[],
  );

  /// The user's profile, injected at the end of the system prompt. App-level
  /// only: a profile is the user's, not a project's. Null means nothing is
  /// injected. Its fields merge one by one ([SyncedProfile]), so a field
  /// edited on each device both stay.
  static const profile = Setting<Profile>(
    "profile",
    _profileCodec,
    reach: SettingReach.everyDevice,
    merge: SyncedProfile(),
  );

  /// How the agent words its replies. App-level default; a project can
  /// override it. [Tone.none] adds nothing to the prompt.
  static const tone = DefaultedSetting<Tone>(
    "tone",
    EnumCodec(Tone.values),
    scopes: {SettingScope.app, SettingScope.project},
    reach: SettingReach.everyDevice,
    fallback: Tone.none,
  );

  /// Whether the agent numbers the web pages a reply drew on and lists them
  /// at the end of it. It names what it used, never a search it was not
  /// asked to make. App-level default; a project can override it.
  static const citations = DefaultedSetting<bool>(
    "citations",
    BoolCodec(),
    scopes: {SettingScope.app, SettingScope.project},
    reach: SettingReach.everyDevice,
    fallback: false,
  );

  /// Whether a turn credits github.com/Entoli as a co-author on the commits it
  /// writes. Off, it adds no attribution at all. App-level only: it is the
  /// user's say, not a project's.
  static const madeUsingEntoli = DefaultedSetting<bool>(
    "madeUsingEntoli",
    BoolCodec(),
    reach: SettingReach.everyDevice,
    fallback: defaultMadeUsingEntoli,
  );

  static const defaultMadeUsingEntoli = true;

  /// Whether the app is light, dark, or follows the system. App-level only:
  /// a palette is the app's, not a chat's.
  static const appTheme = DefaultedSetting<AppTheme>(
    "appTheme",
    EnumCodec(AppTheme.values),
    reach: SettingReach.thisDevice,
    fallback: AppTheme.system,
  );

  /// The language the interface is in, the system's by default. App-level
  /// only, like the theme.
  static const language = DefaultedSetting<AppLanguage>(
    "language",
    EnumCodec(AppLanguage.values),
    reach: SettingReach.thisDevice,
    fallback: AppLanguage.system,
  );

  /// Whether the new-chat screen offers a chip per `/skill` and `@agent` the
  /// library holds. Off, the row is absent from the screen rather than a blank
  /// one, and the composer's menus are the only place those are named.
  static const showCommandChips = DefaultedSetting<bool>(
    "showCommandChips",
    BoolCodec(),
    reach: SettingReach.thisDevice,
    fallback: false,
  );

  /// Whether a chat's title bar has a button for the chapter rail where the
  /// rail does not fit beside the conversation.
  static const showChapterRailButton = DefaultedSetting<bool>(
    "showChapterRailButton",
    BoolCodec(),
    reach: SettingReach.thisDevice,
    fallback: true,
  );

  /// Whether projects of one name on this device and the paired ones are
  /// listed as one project. App-level only.
  static const combinedProjectView = DefaultedSetting<bool>(
    "combinedProjectView",
    BoolCodec(),
    reach: SettingReach.thisDevice,
    fallback: true,
  );

  /// How the user reads and types in the document editor. App-level only.
  static const editor = DefaultedSetting<EditorPreferences>(
    "editor",
    JsonCodec(_decodeEditor, _encodeEditor),
    reach: SettingReach.thisDevice,
    fallback: EditorPreferences(),
  );

  /// How long a temporary chat lives once its TTL is enabled. App-level
  /// default; a project and a chat can override it. [TempChatTtl.off] means
  /// temporary chats are off — chats live forever.
  static const tempChatTtl = DefaultedSetting<TempChatTtl>(
    "tempChatTtl",
    EnumCodec(TempChatTtl.values),
    scopes: {SettingScope.app, SettingScope.project, SettingScope.chat},
    reach: SettingReach.everyDevice,
    fallback: TempChatTtl.off,
  );

  /// Which voice models listen and speak, and which of a multi-voice model's
  /// speakers is used. A model id is the on-device catalog's where its provider
  /// is [localProviderId], and that provider's own otherwise. With nothing to
  /// answer either, the button is off the composer.
  static const voiceRecognitionModelId = Setting<String>(
    "voiceRecognitionModelId",
    StringCodec(),
    reach: SettingReach.everyDevice,
  );

  static const voiceSpeechModelId = Setting<String>(
    "voiceSpeechModelId",
    StringCodec(),
    reach: SettingReach.everyDevice,
  );

  static const voiceSpeaker = DefaultedSetting<int>(
    "voiceSpeaker",
    IntCodec(),
    reach: SettingReach.everyDevice,
    fallback: 0,
  );

  static const voiceRecognitionProviderId = Setting<String>(
    "voiceRecognitionProviderId",
    StringCodec(),
    reach: SettingReach.everyDevice,
  );

  static const voiceSpeechProviderId = Setting<String>(
    "voiceSpeechProviderId",
    StringCodec(),
    reach: SettingReach.everyDevice,
  );

  /// The provider's own name for the voice its speech model reads in, sent as
  /// is. Null sends none, which some providers refuse.
  static const voiceSpeechVoice = Setting<String>(
    "voiceSpeechVoice",
    StringCodec(),
    reach: SettingReach.everyDevice,
  );

  static const voiceStyle = DefaultedSetting<VoiceStyle>(
    "voiceStyle",
    EnumCodec(VoiceStyle.values),
    reach: SettingReach.everyDevice,
    fallback: VoiceStyle.turns,
  );

  /// The chat model that talks in [VoiceStyle.conversation].
  static const voiceTalkerProviderId = Setting<String>(
    "voiceTalkerProviderId",
    StringCodec(),
    reach: SettingReach.everyDevice,
  );

  static const voiceTalkerModelId = Setting<String>(
    "voiceTalkerModelId",
    StringCodec(),
    reach: SettingReach.everyDevice,
  );

  /// The speech-to-speech model a live conversation is held by, and the
  /// provider's own name for the voice it answers in, null taking its default.
  static const voiceLiveProviderId = Setting<String>(
    "voiceLiveProviderId",
    StringCodec(),
    reach: SettingReach.everyDevice,
  );

  static const voiceLiveModelId = Setting<String>(
    "voiceLiveModelId",
    StringCodec(),
    reach: SettingReach.everyDevice,
  );

  static const voiceLiveVoice = Setting<String>(
    "voiceLiveVoice",
    StringCodec(),
    reach: SettingReach.everyDevice,
  );

  /// Which language the device's own engines are asked to hear and speak in,
  /// as a BCP-47 tag. Null is the device's own — see `Voice.systemLanguages`.
  static const voiceLanguage = Setting<String>(
    "voiceLanguage",
    StringCodec(),
    reach: SettingReach.thisDevice,
  );

  /// Whether voice mode opens muted. Off is voice mode listening for as long as
  /// it is on screen; on is for a room where a recogniser transcribes whatever
  /// is loud enough. The key is the name it had when it was called touch to
  /// speak.
  static const voiceStartsMuted = DefaultedSetting<bool>(
    "voiceTouchToSpeak",
    BoolCodec(),
    reach: SettingReach.thisDevice,
    fallback: false,
    advancedAt: _advancedInApp,
  );

  /// Which project the system's assistant gesture opens a chat in. Null is the
  /// default project, the same null `selectedProjectProvider` uses. App-level:
  /// the assistant is the app's, not a conversation's. See issue #54.
  static const assistantProject = Setting<String>(
    "assistantProject",
    StringCodec(),
    reach: SettingReach.thisDevice,
  );

  /// Which view the assistant gesture opens. App-level, for the same reason.
  static const assistantView = DefaultedSetting<AssistantView>(
    "assistantView",
    EnumCodec(AssistantView.values),
    reach: SettingReach.thisDevice,
    fallback: AssistantView.chat,
  );

  /// The Linux the agent's commands run inside, by catalog id. Null is Android
  /// itself, which is what an existing `settings.json` already says by saying
  /// nothing. App-level: which machine the agent is on is the app's.
  static const rootfsId = Setting<String>(
    "rootfsId",
    StringCodec(),
    reach: SettingReach.thisDevice,
    away: SettingAway.defaulted,
  );

  /// How many on-device models may be loaded at once, capped at
  /// [maxLocalModelsAllowed]. One is the default because each is a process
  /// holding weights and a gigabyte of KV cache; two makes a small model naming
  /// chats beside a large one answering them worth setting.
  static const maxLocalModels = DefaultedSetting<int>(
    "maxLocalModels",
    IntCodec(min: 1, max: maxLocalModelsAllowed),
    reach: SettingReach.thisDevice,
    away: SettingAway.defaulted,
    fallback: 1,
    advancedAt: _advancedInApp,
  );

  /// The accelerator it is offloaded to, by the name `--list-devices` gave it.
  /// Null is auto — the best one the phone turned out to have — and
  /// `LocalDevice.cpu` is how the picker rules them all out. Stored as the name
  /// rather than as a kind, because that is the string the server is passed and
  /// a phone can have two of the same kind.
  static const localModelDevice = Setting<String>(
    "localModelDevice",
    StringCodec(),
    reach: SettingReach.thisDevice,
    away: SettingAway.defaulted,
    advancedAt: _advancedInApp,
  );

  /// How much context every on-device model is loaded with, or null to let each
  /// one answer for itself — `LocalModel.defaultContext`, its KV cache cost
  /// divided into [kvBudgetBytes]. Set here, it overrides that for all of them.
  static const localModelContext = Setting<int>(
    "localModelContext",
    IntCodec(),
    reach: SettingReach.thisDevice,
    away: SettingAway.defaulted,
    advancedAt: _advancedInApp,
  );

  /// Whether to warm an on-device model's system-prompt KV in the background
  /// when it is set as a default, so the first chat does not pay the whole
  /// prompt at once. Off by default: it is minutes of the CPU on a phone, so it
  /// is the user's to ask for. See "Prefilling the system prompt" in
  /// `packages/entoli_app/lib/data/local/AGENTS.md`.
  static const localModelPrefill = DefaultedSetting<bool>(
    "localModelPrefill",
    BoolCodec(),
    reach: SettingReach.thisDevice,
    away: SettingAway.defaulted,
    fallback: false,
    advancedAt: _advancedInApp,
  );

  /// How many CPU cores the model server may run on, or null for the default —
  /// every big core (`bigCoreCount`). Lowering it trades tokens-per-second for
  /// battery, which is the only reason to. Read per launch, so a change reaches
  /// the next server rather than the running one.
  static const localModelThreads = Setting<int>(
    "localModelThreads",
    IntCodec(),
    reach: SettingReach.thisDevice,
    away: SettingAway.defaulted,
    advancedAt: _advancedInApp,
  );

  /// How many prompt prefixes the on-device provider keeps warmed on disk, so
  /// reopening a chat restores its KV rather than reprocessing it. Null is the
  /// default (10) and `0` is off — nothing is written.
  ///
  /// One prompt is one request to the model, so it is neither per chat nor per
  /// turn: a turn writes one for each step it takes, and the bound is over
  /// every chat at once. See "Persisting the KV cache to disk" in
  /// `packages/entoli_app/lib/data/local/AGENTS.md`.
  static const localModelKvCachePrompts = Setting<int>(
    "localModelKvCachePrompts",
    IntCodec(),
    reach: SettingReach.thisDevice,
    away: SettingAway.defaulted,
    advancedAt: _advancedInApp,
  );

  /// This device's name as paired devices see it. Null falls back to
  /// "Entoli " plus a fingerprint prefix in [SyncHub].
  static const deviceName = Setting<String>(
    "deviceName",
    StringCodec(),
    reach: SettingReach.thisDevice,
    sync: false,
  );

  /// A user-supplied WebSocket relay endpoint for pairing over the internet.
  /// Empty or null means relay is off and only pairing over the local network
  /// works.
  static const syncRelayUrl = Setting<String>(
    "syncRelayUrl",
    StringCodec(),
    reach: SettingReach.thisDevice,
    sync: false,
    advancedAt: _advancedInApp,
  );

  /// Whether paired devices are connected on their own, at launch and when
  /// one drops, rather than only where Connect is pressed.
  static const syncAutoConnect = DefaultedSetting<bool>(
    "syncAutoConnect",
    BoolCodec(),
    reach: SettingReach.thisDevice,
    sync: false,
    fallback: true,
    advancedAt: _advancedInApp,
  );

  /// Whether this device pairs with, and is reached by, the user's others
  /// through their iCloud account. Read only where there is iCloud.
  static const icloudSync = DefaultedSetting<bool>(
    "icloudSync",
    BoolCodec(),
    reach: SettingReach.thisDevice,
    sync: false,
    fallback: true,
    advancedAt: _advancedInApp,
  );

  /// Whether a connected peer holds the process open off screen, as a
  /// foreground service with a notification naming the connected devices and
  /// a Disconnect action. Off by default: the cost is a wake lock and a
  /// persistent notification for as long as a device is connected. Android
  /// only; a no-op everywhere a foreground service cannot be started.
  static const syncKeepAlive = DefaultedSetting<bool>(
    "syncKeepAlive",
    BoolCodec(),
    reach: SettingReach.thisDevice,
    sync: false,
    fallback: false,
  );

  /// Whether a paired device's chats are kept here for when it is away,
  /// where the chat does not say: see [keepOffline].
  static const keepChatsOffline = DefaultedSetting<bool>(
    "keepChatsOffline",
    BoolCodec(),
    reach: SettingReach.thisDevice,
    sync: false,
    fallback: false,
  );

  /// TURN server URL for NAT traversal. Bring-your-own; STUN defaults are
  /// public. Null means no TURN, so symmetric-NAT pairs fail honestly.
  static const turnUrl = Setting<String>(
    "turnUrl",
    StringCodec(),
    reach: SettingReach.thisDevice,
    sync: false,
    advancedAt: _advancedInApp,
  );

  /// TURN credentials, stored beside the URL. Null where the TURN server
  /// needs none (rare) or none is configured. The password is not here: it is
  /// a secret, and lives in the [AppSecrets] store beside the sync identity.
  static const turnUsername = Setting<String>(
    "turnUsername",
    StringCodec(),
    reach: SettingReach.thisDevice,
    sync: false,
    advancedAt: _advancedInApp,
  );

  /// How many times a turn that died on a retryable error is carried on
  /// automatically before it is left failed. `0` is off: the turn stops where
  /// it failed and the Continue bar is the only way on.
  static const turnRetries = DefaultedSetting<int>(
    "turnRetries",
    IntCodec(min: 0, max: maxTurnRetries),
    reach: SettingReach.thisDevice,
    sync: false,
    fallback: defaultTurnRetries,
    advancedAt: _advancedInApp,
  );

  /// Whether a new project starts with Omada on, so the user who wants a
  /// workspace of teams does not flip the toggle per project. Baked into the
  /// project at creation; existing projects and the built-ins are untouched.
  static const omadaByDefault = DefaultedSetting<bool>(
    "omadaByDefault",
    BoolCodec(),
    reach: SettingReach.everyDevice,
    fallback: false,
  );

  /// How many handoff generations one Omada round may run — dispatch waves,
  /// not turns: a three-member fan-out is one generation. The user's message
  /// is generation one and uncapped; this bounds the waves that follow, and
  /// the user speaking resets the count. A project's
  /// `ProjectSettings.omadaMaxGenerations` overrides it per project.
  static const omadaMaxGenerations = DefaultedSetting<int>(
    "omadaMaxGenerations",
    IntCodec(),
    scopes: {SettingScope.app, SettingScope.project},
    reach: SettingReach.everyDevice,
    fallback: defaultOmadaMaxGenerations,
    advancedAt: _advancedInApp,
  );

  /// The room's scheduling default for a project that picked none of its own:
  /// sequential runs the schedule one turn at a time, parallel answers with one
  /// turn per member at once, and relay answers what a reply names the moment
  /// it is written. `ProjectSettings.omadaOrdering` overrides it per project;
  /// when neither names one the round runs relay.
  static const omadaOrdering = Setting<OmadaOrdering>(
    "omadaOrdering",
    EnumCodec(OmadaOrdering.values),
    scopes: {SettingScope.app, SettingScope.project},
    reach: SettingReach.everyDevice,
    advancedAt: _advancedInAppAndProject,
  );

  /// How many model calls one turn may make before it stops for the user —
  /// the step limit the backend runs under. Null is the backend's own
  /// default; [turnMaxStepsOff] removes the limit. The value rides every
  /// turn, an Omada member turn included, and the round's own bound is
  /// `omadaMaxGenerations` beside it.
  static const turnMaxSteps = Setting<int>(
    "turnMaxSteps",
    IntCodec(),
    scopes: {SettingScope.app, SettingScope.project},
    reach: SettingReach.everyDevice,
    advancedAt: _advancedInAppAndProject,
  );

  /// See [defaultSubAgentMaxDepth].
  static const subAgentMaxDepth = DefaultedSetting<int>(
    "subAgentMaxDepth",
    IntCodec(min: 1, max: 5),
    reach: SettingReach.everyDevice,
    fallback: defaultSubAgentMaxDepth,
    advancedAt: _advancedInApp,
  );

  /// Whether the conversation is summarized when it grows past
  /// [autoCompactPercent] of the model's window — the auto half of compaction,
  /// which bounds a long chat without a prompt of its own. The manual half is
  /// `/compact`, and needs nothing here.
  static const autoCompact = DefaultedSetting<bool>(
    "autoCompact",
    BoolCodec(),
    reach: SettingReach.everyDevice,
    fallback: defaultAutoCompact,
    advancedAt: _advancedInApp,
  );

  /// The share of the context window auto-compact acts at. A named constant
  /// so the settings row's "Default (90%)" and the controller's check are one
  /// number.
  static const autoCompactPercent = DefaultedSetting<int>(
    "autoCompactPercent",
    IntCodec(min: 10, max: 95),
    reach: SettingReach.everyDevice,
    fallback: defaultAutoCompactPercent,
    advancedAt: _advancedInApp,
  );

  /// The most context a chat is let grow to, in tokens: the window
  /// [autoCompactPercent] is a share of is the model's own or this, whichever is
  /// smaller, and this where the catalog does not know the model. The
  /// summarizer's own ask is held to the model's real window where it is known,
  /// this only where it is not.
  static const totalContext = DefaultedSetting<int>(
    "totalContext",
    IntCodec(min: minTotalContext, max: maxTotalContext),
    reach: SettingReach.everyDevice,
    fallback: defaultTotalContext,
    advancedAt: _advancedInApp,
  );

  /// How many tokens of the user's own recent messages a summary keeps word
  /// for word above itself. Zero lets the summary stand for all of them, as
  /// every compaction did before there was a budget for them.
  static const userTailTokens = DefaultedSetting<int>(
    "userTailTokens",
    IntCodec(min: 0, max: maxUserTailTokens),
    reach: SettingReach.everyDevice,
    fallback: defaultUserTailTokens,
    advancedAt: _advancedInApp,
  );

  /// Whether a tool result older than the last [elideToolResultsKeep] is
  /// replaced by a note that it was elided, so a long chat's old output stops
  /// filling the context. The log keeps every result: this is the projection,
  /// and calling the tool again brings the result back.
  static const elideToolResults = DefaultedSetting<bool>(
    "elideToolResults",
    BoolCodec(),
    reach: SettingReach.everyDevice,
    fallback: false,
    advancedAt: _advancedInApp,
  );

  /// How many of the newest tool results are sent whole while
  /// [elideToolResults] is on. Zero is a value: every result is elided.
  static const elideToolResultsKeep = DefaultedSetting<int>(
    "elideToolResultsKeep",
    IntCodec(min: 0, max: maxElideToolResultsKeep),
    reach: SettingReach.everyDevice,
    fallback: defaultElideToolResultsKeep,
    advancedAt: _advancedInApp,
  );

  /// Whether every reply is held to [responseLength], over what models.dev
  /// says each model can write. Off, [responseLength] is only the fallback
  /// for a model whose own limit is not known.
  static const capResponseLength = DefaultedSetting<bool>(
    "capResponseLength",
    BoolCodec(),
    reach: SettingReach.everyDevice,
    fallback: false,
    advancedAt: _advancedInApp,
  );

  /// The most tokens one reply may run to: the cap where
  /// [capResponseLength] is on, and the limit a model with no known one gets
  /// where it is off. See "How long a reply may be" in
  /// `packages/entoli_core/lib/agent/llm/AGENTS.md`.
  static const responseLength = DefaultedSetting<int>(
    "responseLength",
    IntCodec(min: minResponseLength, max: maxResponseLength),
    reach: SettingReach.everyDevice,
    fallback: defaultResponseLength,
    advancedAt: _advancedInApp,
  );

  /// Whether the welcome tour was finished with its licence ticked: what first
  /// launch reads to decide whether to show the tour, and what its Done
  /// writes. A file may still carry `welcomeSeen`, which nothing reads, so
  /// such an install walks the tour once more.
  static const licenceAccepted = DefaultedSetting<bool>(
    "licenceAccepted",
    BoolCodec(),
    reach: SettingReach.thisDevice,
    fallback: false,
  );

  /// Whether the user has been asked for a provider: past the tour, a launch
  /// where this is off asks again. Only a migration that takes providers
  /// away turns it off.
  static const providerSet = DefaultedSetting<bool>(
    "providerSet",
    BoolCodec(),
    reach: SettingReach.thisDevice,
    fallback: true,
  );

  /// Whether the app checks the latest release at startup and puts the newer
  /// build in place of this one, where the platform can do that — the three
  /// desktops are, and each sees the row. Written only when off, so a settings
  /// file from before it existed gets the on default. See `app_update.dart`
  /// for what the check does.
  static const autoUpdate = DefaultedSetting<bool>(
    "autoUpdate",
    BoolCodec(),
    reach: SettingReach.thisDevice,
    fallback: true,
  );

  /// Whether the update's progress notice is shown while a newer release is
  /// downloaded. Written only when off, like [autoUpdate].
  static const updateIndicators = DefaultedSetting<bool>(
    "updateIndicators",
    BoolCodec(),
    reach: SettingReach.thisDevice,
    fallback: true,
  );

  /// Whether Settings draws the settings marked [Setting.advancedAt] even
  /// where they hold their default. Only what is drawn changes.
  static const showAdvanced = DefaultedSetting<bool>(
    "showAdvanced",
    BoolCodec(),
    reach: SettingReach.thisDevice,
    fallback: false,
  );

  /// The browser the agent drives: null off, `embedded` for the downloaded
  /// Helium, or a Chromium-family executable's path. On the phones the
  /// WebView is on by default: null and `webview` are on, `off` is off. See
  /// "On Android" in `packages/entoli_browser/lib/AGENTS.md`.
  static const agentBrowser = Setting<String>(
    "agentBrowser",
    StringCodec(),
    reach: SettingReach.thisDevice,
  );

  /// Whether that browser runs with a window. Hidden by default, with its
  /// user agent cleared of "Headless"; the agent can still show it for the
  /// user to finish a check.
  static const agentBrowserVisible = DefaultedSetting<bool>(
    "agentBrowserVisible",
    BoolCodec(),
    reach: SettingReach.thisDevice,
    fallback: false,
    advancedAt: _advancedInApp,
  );

  /// How long a desktop browser tab may go unused before its page is closed.
  static const agentBrowserIdle = DefaultedSetting<BrowserIdle>(
    "agentBrowserIdle",
    EnumCodec(BrowserIdle.values),
    reach: SettingReach.thisDevice,
    fallback: BrowserIdle.tenMinutes,
  );

  /// Who is asked before the browser's agent opens a page or acts on one.
  /// The classifier by default: the ordinary action runs, and anything
  /// uncertain is put to the user.
  static const agentBrowserApproval = DefaultedSetting<BrowserApproval>(
    "agentBrowserApproval",
    EnumCodec(BrowserApproval.values),
    reach: SettingReach.everyDevice,
    fallback: BrowserApproval.classifier,
  );

  /// Who picks what the agent uploads: its own scope, so the user can take
  /// uploads from the agent and leave it everything else.
  static const agentBrowserUploads = DefaultedSetting<BrowserUploadPolicy>(
    "agentBrowserUploads",
    EnumCodec(BrowserUploadPolicy.values),
    reach: SettingReach.everyDevice,
    fallback: BrowserUploadPolicy.classifier,
    advancedAt: _advancedInApp,
  );

  // A project's and a chat's own.

  /// Whether the project keeps an auto-memory store of its own: inherit
  /// shares the default project's.
  static const memory = Setting<Tristate>(
    "memory",
    EnumCodec(Tristate.values),
    scopes: {SettingScope.project},
    reach: SettingReach.everyDevice,
  );

  /// Whether this project's chats can carry several agents in one round. A
  /// user project's toggle; a built-in's answer is its spec, in code. Written
  /// only when on.
  static const omada = Setting<bool>(
    "omada",
    BoolCodec(),
    scopes: {SettingScope.project},
    reach: SettingReach.everyDevice,
  );

  /// What the new-chat screen asks over the project's badge. Empty is a
  /// value here, the screen asking nothing, where absent is the app default.
  static const description = Setting<String>(
    "description",
    StringCodec(keepEmpty: true),
    scopes: {SettingScope.project},
    reach: SettingReach.everyDevice,
  );

  /// The command rules a project or a chat adds to the app's.
  static const permissions = Setting<List<PermissionRule>>(
    "permissions",
    _rulesCodec,
    scopes: {SettingScope.project, SettingScope.chat},
    reach: SettingReach.thisDevice,
    away: SettingAway.defaulted,
  );

  /// The machine paths every turn may write to. See "Work folders" in
  /// `packages/entoli_app/lib/ui/settings/AGENTS.md`.
  static const writableDirs = Setting<List<String>>(
    "writableDirs",
    StringListCodec(),
    scopes: {SettingScope.project, SettingScope.chat},
    reach: SettingReach.thisDevice,
    away: SettingAway.defaulted,
  );

  /// The machine folder a project's work is in. See "Project folder" in
  /// `packages/entoli_app/lib/ui/settings/AGENTS.md`.
  static const projectFolder = Setting<String>(
    "projectFolder",
    StringCodec(),
    scopes: {SettingScope.project},
    reach: SettingReach.thisDevice,
    away: SettingAway.defaulted,
  );

  /// Whether commands on the machine run under Landlock at all. Unset
  /// inherits, and the default project's unset is on. A guest's rootfs is its own
  /// boundary and this does not reach it.
  static const sandbox = DefaultedSetting<bool>(
    "sandbox",
    BoolCodec(),
    fallback: true,
    scopes: {SettingScope.project, SettingScope.chat},
    reach: SettingReach.thisDevice,
    away: SettingAway.defaulted,
  );

  /// Whether each `SandboxGrant` is granted. Unset inherits, and the
  /// default project's unset is on.
  static const sandboxTemps = DefaultedSetting<bool>(
    "sandboxTemps",
    BoolCodec(),
    fallback: true,
    scopes: {SettingScope.project},
    reach: SettingReach.thisDevice,
    away: SettingAway.defaulted,
  );
  static const sandboxCaches = DefaultedSetting<bool>(
    "sandboxCaches",
    BoolCodec(),
    fallback: true,
    scopes: {SettingScope.project},
    reach: SettingReach.thisDevice,
    away: SettingAway.defaulted,
  );
  static const sandboxToolchains = DefaultedSetting<bool>(
    "sandboxToolchains",
    BoolCodec(),
    fallback: true,
    scopes: {SettingScope.project},
    reach: SettingReach.thisDevice,
    away: SettingAway.defaulted,
  );
  static const sandboxGit = DefaultedSetting<bool>(
    "sandboxGit",
    BoolCodec(),
    fallback: true,
    scopes: {SettingScope.project},
    reach: SettingReach.thisDevice,
    away: SettingAway.defaulted,
  );

  /// The chat's own model and the provider it is reached through: both or
  /// neither, unset following the project's and the app's default.
  static const model = Setting<String>(
    "model",
    StringCodec(),
    scopes: {SettingScope.chat},
    reach: SettingReach.everyDevice,
  );
  static const provider = Setting<String>(
    "provider",
    StringCodec(),
    scopes: {SettingScope.chat},
    reach: SettingReach.everyDevice,
  );

  /// Whether this chat keeps out of the auto-memory: the recall, the
  /// extraction and the memory tools. The instruction files keep reaching it.
  /// Unset follows the project, and a project that takes the subsystem away
  /// cannot be given it back from here.
  static const memoryOff = Setting<bool>(
    "memoryOff",
    BoolCodec(),
    scopes: {SettingScope.chat},
    reach: SettingReach.everyDevice,
  );

  /// Whether paired devices keep this chat for when its device is away.
  /// Unset, each goes by its own [keepChatsOffline].
  static const keepOffline = Setting<bool>(
    "keepOffline",
    BoolCodec(),
    scopes: {SettingScope.chat},
    reach: SettingReach.everyDevice,
  );

  /// A chat nobody watches — a trigger's new one. Every turn on it drops
  /// `ask_user` and `task`, since nobody is there to answer or to need the
  /// fan-out, and suppresses the title model, since a trigger already named
  /// the chat.
  static const headless = Setting<bool>(
    "headless",
    BoolCodec(),
    scopes: {SettingScope.chat},
    reach: SettingReach.everyDevice,
  );
}

List<McpServerConfig>? _mcpServersFrom(Object? raw) =>
    raw is List ? mcpServersFrom(raw) : null;

Object _mcpServersJson(List<McpServerConfig> servers) => [
  for (final server in servers) server.toJson(),
];

bool _noMcpServers(List<McpServerConfig> servers) => servers.isEmpty;
