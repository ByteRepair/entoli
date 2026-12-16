import "l10n/translation.dart";
import "model_info.dart";

/// What two provider names are told apart by: not case, nor the space around
/// them. A device keeps them unique by it, and a sync too.
String providerNameKey(String name) => name.trim().toLowerCase();

/// The field a provider's hand-added models are written under.
const customModelsKey = "customModels";

/// [base], or where [taken] says it is in use, numbered on from 02 — the
/// unnumbered one being the first.
String freeProviderName(String base, bool Function(String name) taken) {
  if (!taken(base)) return base;
  for (var n = 2; ; n++) {
    final numbered = "$base-${n.toString().padLeft(2, "0")}";
    if (!taken(numbered)) return numbered;
  }
}

/// Which wire format a provider speaks. Everything that copied OpenAI's
/// `/chat/completions` is [openai]; Anthropic's `/messages` is its own.
/// The CLI ones are no wire at all: another harness's command-line program,
/// run on this machine, answers in the model's place.
enum LlmApi {
  openai,
  anthropic,
  claudeCli(isCli: true),
  codexCli(isCli: true),
  copilotCli(isCli: true),
  antigravityCli(isCli: true);

  const LlmApi({this.isCli = false});

  /// Whether it is a program run here rather than an endpoint reached over
  /// HTTP: what it is configured with is an executable and an environment,
  /// not a base URL and a key.
  final bool isCli;
}

/// An endpoint the agent can call, as the user configured it. Held in
/// `settings.json` rather than guessed from environment variables: the same
/// key reaches half a dozen gateways, and only the base URL says which one.
/// The key itself is not here — it is stored per id in the secret store
/// (`AppSecrets`), or named by [apiKeyEnv] and read from the environment.
class LlmProviderConfig {
  const LlmProviderConfig({
    this.id = "",
    required this.api,
    required this.baseUrl,
    this.name,
    this.catalogId,
    this.apiKeyEnv,
    this.modelsEndpoint,
    this.defaultModelId,
    this.defaultLightModelId,
    this.customModels = const [],
    this.command,
    this.env = const {},
  });

  /// What the settings, the secret store and every chat name it by: a UUID,
  /// fixed when it is added, so [name] can change without moving anything.
  /// Empty on a preset and on one not added yet; adding it gives it one.
  final String id;
  final LlmApi api;

  /// The versioned root, e.g. `https://api.openai.com/v1`. Paths are appended
  /// to it, so a gateway that lives under a prefix works unchanged.
  final String baseUrl;

  /// What the user calls it, unique among the providers: two entries for one
  /// service are told apart by it.
  final String? name;

  /// Its provider id on models.dev, whose models it offers. Null matches it by
  /// [baseUrl] alone.
  final String? catalogId;

  final String? apiKeyEnv;

  /// Where to list its models in place of models.dev's, e.g.
  /// `http://localhost:11434/v1/models`. Null lists models.dev's.
  final String? modelsEndpoint;

  /// The model a new chat is answered by when the user picks this provider's
  /// "Default" entry, and the one the title, memory and classifier pickers
  /// resolve to through [defaultLightModelId] when theirs is unset. Null means
  /// the provider names no recommendation: picking Default there has nothing
  /// to resolve to, which reads as None.
  final String? defaultModelId;

  /// The light model behind the title, memory and classifier roles.
  final String? defaultLightModelId;

  /// Models the user described by hand, for what models.dev does not list —
  /// a fine-tune, a private deployment. Ahead of the catalog's on a clash.
  final List<ModelInfo> customModels;

  ModelInfo? customModel(String id) =>
      customModels.where((m) => m.id == id).firstOrNull;

  /// The program a CLI provider runs: a path, or a bare name looked up on
  /// `PATH`. Null runs the provider's own default name. Unread by an HTTP one.
  final String? command;

  /// Variables a CLI provider's program runs with, over the app's own
  /// environment. Unread by an HTTP one.
  final Map<String, String> env;

  String get displayName => name ?? id;

  /// [lookup] reads the app's own environment and whatever settings adds, so a
  /// key can be named there instead of pasted here.
  String? resolveKeyWith(String? Function(String name) lookup) {
    final name = apiKeyEnv;
    if (name == null) return null;
    final value = lookup(name);
    return (value == null || value.isEmpty) ? null : value;
  }

  String? resolveKey(Map<String, String> environment) =>
      resolveKeyWith((name) => environment[name]);

  /// Which field a role's `Default` entry resolves to: the chat default for
  /// the LLM field, the light one for title, memory and classifier. Named
  /// here so every picker, and the backend's null-model resolution, read the
  /// same two rules rather than spelling them as lambdas at each site.
  static String? chatDefaultOf(LlmProviderConfig config) =>
      config.defaultModelId;

  static String? lightDefaultOf(LlmProviderConfig config) =>
      config.defaultLightModelId;

  LlmProviderConfig copyWith({
    String? id,
    LlmApi? api,
    String? baseUrl,
    String? name,
    String? catalogId,
    String? apiKeyEnv,
    String? modelsEndpoint,
    String? defaultModelId,
    String? defaultLightModelId,
    List<ModelInfo>? customModels,
    String? command,
    Map<String, String>? env,
  }) => LlmProviderConfig(
    id: id ?? this.id,
    api: api ?? this.api,
    baseUrl: baseUrl ?? this.baseUrl,
    name: name ?? this.name,
    catalogId: catalogId ?? this.catalogId,
    apiKeyEnv: apiKeyEnv ?? this.apiKeyEnv,
    modelsEndpoint: modelsEndpoint ?? this.modelsEndpoint,
    defaultModelId: defaultModelId ?? this.defaultModelId,
    defaultLightModelId: defaultLightModelId ?? this.defaultLightModelId,
    customModels: customModels ?? this.customModels,
    command: command ?? this.command,
    env: env ?? this.env,
  );

  Map<String, dynamic> toJson() => {
    "id": id,
    "api": api.name,
    "baseUrl": baseUrl,
    "name": displayName,
    if (catalogId != null) "catalogId": catalogId,
    if (apiKeyEnv != null) "apiKeyEnv": apiKeyEnv,
    if (modelsEndpoint != null) "modelsEndpoint": modelsEndpoint,
    if (defaultModelId != null) "defaultModelId": defaultModelId,
    if (defaultLightModelId != null) "defaultLightModelId": defaultLightModelId,
    if (customModels.isNotEmpty)
      customModelsKey: {for (final m in customModels) m.id: m.toJson()},
    if (command != null) "command": command,
    if (env.isNotEmpty) "env": env,
  };

  /// What of it another machine can use: all but the id, which names it, and
  /// a CLI's program and environment, which are paths and values on this
  /// machine. [fromPortable] reads it back.
  Map<String, dynamic> toPortableJson() =>
      toJson()..removeWhere((key, _) => _machineFields.contains(key));

  static const _machineFields = {"id", "command", "env"};

  /// [json], a [toPortableJson], as the provider [id], keeping [here]'s
  /// program and environment where this machine has it.
  static LlmProviderConfig? fromPortable(
    String id,
    Map<String, dynamic> json, {
    LlmProviderConfig? here,
  }) => fromJson({
    ...json,
    "id": id,
    "command": ?here?.command,
    if (here != null && here.env.isNotEmpty) "env": here.env,
  });

  /// Null for anything that does not name an id and, unless it is a CLI, a
  /// base URL: a half-written entry is worse than a missing one, because it
  /// fails at the first prompt. An API this build does not know is a later
  /// build's, read as OpenAI's.
  static LlmProviderConfig? fromJson(Object? value) {
    if (value is! Map) return null;
    final id = value["id"];
    final api = LlmApi.values.asNameMap()[value["api"]] ?? LlmApi.openai;
    final baseUrl = value["baseUrl"] ?? (api.isCli ? "" : null);
    if (id is! String ||
        id.isEmpty ||
        baseUrl is! String ||
        (baseUrl.isEmpty && !api.isCli)) {
      return null;
    }
    final env = value["env"];
    final custom = value[customModelsKey];
    return LlmProviderConfig(
      id: id,
      api: api,
      baseUrl: baseUrl,
      name: value["name"] as String?,
      catalogId: value["catalogId"] as String?,
      apiKeyEnv: value["apiKeyEnv"] as String?,
      modelsEndpoint: value["modelsEndpoint"] as String?,
      defaultModelId: value["defaultModelId"] as String?,
      defaultLightModelId: value["defaultLightModelId"] as String?,
      customModels: [
        if (custom is Map)
          for (final MapEntry(:key, :value) in custom.entries)
            if (key is String && value is Map) ModelInfo.fromJson(key, value),
      ],
      command: value["command"] as String?,
      env: {
        if (env is Map)
          for (final MapEntry(:key, :value) in env.entries)
            if (key is String && value is String) key: value,
      },
    );
  }
}

/// What a provider's terms say happens to the prompts sent to it.
enum PromptUse {
  /// Never leaves the machine.
  local,

  /// Not kept or trained on, by the provider's own terms, with no setting
  /// that would have it.
  notTrained,

  /// Not trained on unless the account opts in: off by default, but a
  /// setting away, so the account's settings are what keep it private.
  notTrainedUnlessOptedIn,

  /// Up to whichever upstream a request is routed to.
  dependsOnRoute,

  /// The free tier trains on prompts and may have them read by people; the
  /// paid tier does not.
  trainedWhenFree,

  /// The terms do not say for the free tier.
  unstated,
}

/// What the Add provider page filters on. A filter of several asks for a
/// provider carrying every one, so Free and Private together is nothing: no
/// free tier is private.
enum ProviderTag {
  /// Not trained on, or never leaving the machine, with no setting that
  /// could change it.
  private(TagGroup.privacy),

  /// Not trained on unless the account turns it on: off by default, but a
  /// setting away.
  optInCollection(TagGroup.privacy),

  /// Trained on unless the account turns it off, or pays for a plan that
  /// is not: on by default.
  optOutCollection(TagGroup.privacy),

  /// A hosted service someone pays for. A model run here is neither this
  /// nor [free]: there is no service to pay or not.
  paid(TagGroup.cost),

  /// A hosted service with a free tier.
  free(TagGroup.cost);

  const ProviderTag(this.group);

  Phrase get label => Phrase(
    (tr) => switch (this) {
      private => tr.model.private,
      optInCollection => tr.model.optInDataCollection,
      optOutCollection => tr.model.optOutDataCollection,
      paid => tr.model.paid,
      free => tr.model.free,
    },
  );

  /// The filters it is one of: what is done with the prompts, or what it
  /// costs. A filter picks at most one of a group.
  final TagGroup group;
}

enum TagGroup { privacy, cost }

/// What the Add provider list says about a preset, beside its name. Held by the
/// provider's class rather than its config, so it is never written into
/// `settings.json` and a policy change is a release, not a migration.
class PresetTerms {
  const PresetTerms({
    required this.maker,
    required this.prompts,
    this.freeTier,
    this.policy,
    this.keyUrl,
  });

  /// The company behind it, which the Add provider page groups and filters
  /// by: a constant, not the preset's label, which a rename would split.
  final String maker;

  final PromptUse prompts;

  /// Non-null where the preset can be used for free and that comes at a cost
  /// to privacy: what the user is told, and must accept, before adding it.
  final Phrase? freeTier;

  final String? policy;

  /// The provider's own page for making a key, null where none is needed.
  final String? keyUrl;
}

/// What a model choice whose provider is not configured here says, in the
/// turn's error and under the picker alike: the model, and the provider's
/// id, which is all that is left of it.
String missingProviderMessage(
  Translations tr,
  String? model,
  String providerId,
) => tr.model.theModelProviderIdId(
  id: providerId,
  model: model ?? tr.common.defaultLabel,
);
