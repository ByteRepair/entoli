import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:collection/collection.dart";
import "package:entoli_core/model/llm_provider.dart";
import "package:entoli_core/model/local_model.dart" show isShortAskModel;
import "package:entoli_core/model/model_capability.dart";
import "package:entoli_core/model/model_registry.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/transcript/reader.dart" show SettingReader;
import "package:entoli_core/agent/llm/hosted_models.dart";
import "package:entoli_core/agent/llm/providers/provider.dart"
    show LlmProvider, resolveIn;
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/transcript/translation.dart";

import "../core/l10n/translation.dart";
import "../providers.dart"
    show
        appSettingsProvider,
        modelProvidersProvider,
        refOf,
        sortedModelsProvider;
import "model_role.dart";
import "model_trait.dart";

/// One model a picker can offer, with the provider it is reached through.
class CatalogEntry {
  const CatalogEntry(
    this.providerId,
    this.providerName,
    this.info, {
    this.custom = false,
    this.traits = const {},
  });

  /// What the model does, as its provider serves it.
  final Set<ModelTrait> traits;

  final String providerId;
  final String providerName;
  final ModelInfo info;

  /// Added by hand rather than listed by models.dev.
  final bool custom;

  ModelRef get ref => (providerId: providerId, modelId: info.id);

  /// What a search's words are looked for in, lower-cased.
  String get searched =>
      "${info.displayName} ${info.id} $providerName".toLowerCase();
}

/// What a picker offers: each provider's models that [role] can use — the
/// on-device one's, then the configured ones' from the catalog — then whatever
/// the endpoints list that the catalog does not know, a self-hosted server's
/// models.
List<CatalogEntry> catalogEntries(
  ModelCatalog catalog,
  List<LlmProvider> providers,
  List<ModelOption> listed, {
  required ModelRole role,
  ModelHost? host,
}) {
  host ??= ModelHost.resolving();
  // Same-named models — one model through two providers — keep the order the
  // providers are configured in.
  final order = {for (final (i, p) in providers.indexed) p.id: i};
  final described = [
    for (final p in providers)
      for (final m in p.offered(catalog, host)) (provider: p, model: m),
  ];
  // Every model a provider describes, whatever this role makes of it, as each
  // kind it is served as: what the catalog says of one wins over the endpoint
  // naming it.
  final known = described.groupListsBy((d) => (d.provider.id, d.model.info.id));
  final shown = <(String, String)>{};
  return [
    for (final (:provider, :model) in described)
      if (role.offers(model) && shown.add((provider.id, model.info.id)))
        CatalogEntry(
          provider.id,
          provider.displayName,
          model.info,
          custom: provider.config.customModels.any(
            (c) => c.id == model.info.id,
          ),
          traits: ModelTrait.among(
            known[(provider.id, model.info.id)]!.map((d) => d.model),
          ),
        ),
    // Named by their own listing — `<endpoint> · <model>` — and taken to be
    // chat models, since nothing says otherwise: no image model is guessed.
    if (role.chat)
      for (final o in listed)
        if (!known.containsKey((o.providerId, o.modelId)) &&
            (role == ModelRole.shortAsk ||
                !isShortAskModel(o.providerId, o.modelId)))
          _listedEntry(o),
  ]..sort((a, b) {
    final byName = a.info.displayName.toLowerCase().compareTo(
      b.info.displayName.toLowerCase(),
    );
    return byName != 0
        ? byName
        : (order[a.providerId] ?? order.length).compareTo(
            order[b.providerId] ?? order.length,
          );
  });
}

CatalogEntry _listedEntry(ModelOption o) {
  final parts = (o.label ?? o.modelId).split(" · ");
  return CatalogEntry(
    o.providerId,
    parts.length > 1 ? parts.first : o.providerId,
    ModelInfo(id: o.modelId, name: parts.last, toolCall: true),
  );
}

/// What a model pick's field reads as, [nullLabel] where it comes to nothing.
/// A voice model is named by what its
/// provider says of it, since no endpoint lists one, and nothing serving it
/// is as good as nothing chosen. A Default that names no model has nothing
/// to resolve to and reads as the null entry; a model is named by what the
/// catalog calls it, its id where nothing does; and one whose provider has
/// gone, from settings and from the on-device endpoints, leaves nothing that
/// could answer and reads as the null entry too.
String modelFieldLabel({
  required ModelChoice choice,
  required ModelRole role,
  required String nullLabel,
  required String? Function(LlmProviderConfig) defaultOf,
  required List<LlmProviderConfig> providers,
  required List<ModelOption> listed,
  required List<LlmProvider> serving,
  required Translations tr,
}) {
  // A provider's Default reads as one, below, whatever the role.
  if (role.voice && choice.modelId != null) {
    final pick = refOf(choice);
    return (pick == null
                ? null
                : resolveIn<Model>(serving, pick, (_) => ModelHost.resolving()))
            ?.info
            .displayName ??
        nullLabel;
  }
  final provider = providers.firstWhereOrNull((p) => p.id == choice.providerId);
  if (choice.modelId == null) {
    final model = provider == null ? null : defaultOf(provider);
    return model == null
        ? nullLabel
        : tr.models.providerDefaultModel(
            model: model,
            provider: provider!.displayName,
          );
  }
  final reachable =
      provider != null ||
      choice.providerId == null ||
      listed.any((m) => m.providerId == choice.providerId);
  return reachable ? modelName(providers, listed, choice, tr) : nullLabel;
}

/// A chosen model by the name the catalog gives it, then the on-device list's,
/// then its id; "the app default" where nothing is chosen.
String modelName(
  List<LlmProviderConfig> providers,
  List<ModelOption> listed,
  ModelChoice choice,
  Translations tr,
) {
  final provider = providers.firstWhereOrNull((p) => p.id == choice.providerId);
  final model =
      choice.modelId ??
      (provider == null ? null : LlmProviderConfig.chatDefaultOf(provider));
  if (model == null) return tr.models.theAppDefault;
  return modelInfoOf(provider, model)?.name ??
      listed
          // A model stored without its provider, as an older chat's was.
          .firstWhereOrNull(
            (m) =>
                m.modelId == model &&
                (choice.providerId == null ||
                    m.providerId == choice.providerId),
          )
          ?.label ??
      model;
}

/// An entry above the models that stores less than one: the null entry, Off,
/// or a provider's Default and the model it resolves to.
typedef QuickPick = ({
  String? providerId,
  String title,
  String? subtitle,
  bool selected,
});

/// What a picker shows of [entries] beyond the list itself: its quick picks,
/// the favourites it can offer in the order they were starred — the order
/// they were wanted — the providers it can narrow to, and what it says with
/// nothing to show.
({
  List<QuickPick> quick,
  List<CatalogEntry> starred,
  Map<String, String> providers,
  String emptyNote,
  String noneTitle,
})
pickerView({
  required List<CatalogEntry> entries,
  required List<LlmProviderConfig> providers,
  required List<ModelRef> favourites,
  required ModelChoice choice,
  required ModelRole role,
  required String nullLabel,
  String? offLabel,
  required String? Function(LlmProviderConfig) defaultOf,
  required Translations tr,
  bool searching = false,
}) {
  bool picked(String? providerId, String? modelId) =>
      choice.providerId == providerId && choice.modelId == modelId;
  final byRef = {for (final e in entries) e.ref: e};
  final media = searching ? null : role.empty(tr);
  return (
    quick: [
      (
        providerId: null,
        title: nullLabel,
        subtitle: offLabel == null ? null : tr.models.automaticOrder,
        selected: picked(null, null),
      ),
      if (offLabel != null)
        (
          providerId: modelOff.providerId,
          title: offLabel,
          subtitle: null,
          selected: choice == modelOff,
        ),
      for (final p in providers)
        if (defaultOf(p) case final model?)
          (
            providerId: p.id,
            title: tr.models.providerDefault(provider: p.displayName),
            subtitle: modelInfoOf(p, model)?.displayName ?? model,
            selected: picked(p.id, null),
          ),
    ],
    starred: [for (final f in favourites) ?byRef[f]],
    providers: {
      for (final p in providers) p.id: p.displayName,
      for (final e in entries) e.providerId: e.providerName,
    }..removeWhere((id, _) => !entries.any((e) => e.providerId == id)),
    noneTitle: media?.title ?? tr.models.noModelMatches,
    emptyNote: providers.isEmpty && !role.voice
        ? tr.models.addAProviderInSettings
        : media?.note ?? tr.models.notEveryModelIsIn,
  );
}

/// Why a model pick's field is wrong: the provider it names is not here —
/// removed from settings, or a device's model this one has not got — said
/// in the turn error's words, since a turn on it fails and the field must
/// not claim it would run on something else. Only once the list [loaded],
/// so a field opened before it is not briefly an error.
String? modelFieldError({
  required ModelChoice choice,
  required ModelRole role,
  required bool loaded,
  required List<ModelOption> listed,
  required List<LlmProvider> serving,
  required Translations tr,
}) {
  final id = choice.providerId;
  if (role.voice || !loaded || id == null || choice == modelOff) return null;
  if (serving.any((p) => p.id == id) || listed.any((m) => m.providerId == id)) {
    return null;
  }
  return missingProviderMessage(tr, choice.modelId, id);
}

/// What a field whose [modelFieldError] says its provider is gone reads as,
/// translated where it is drawn.
final missingModelLabel = Phrase((tr) => tr.models.selectNewModel);

/// A model pick as its field reads: what it says, what is wrong with it,
/// what its entry storing nothing is called, and the line naming what that
/// entry stands for while it is picked.
class ModelField {
  const ModelField._({
    required this.label,
    required this.error,
    required this.nullEntry,
    required this.using,
  });

  /// [choice] as the app's providers and models stand, watched through
  /// [reader]. [standsFor] is what storing nothing comes to: what Automatic
  /// picks where the setting can be turned off, [offLabel] naming that, else
  /// the level above's.
  factory ModelField.watch(
    SettingReader reader, {
    required ModelChoice choice,
    required ModelRole role,
    required ModelChoice standsFor,
    String? offLabel,
    String? Function(LlmProviderConfig) defaultOf =
        LlmProviderConfig.chatDefaultOf,
  }) {
    final tr = reader.tr;
    final providers = reader.watch(
      appSettingsProvider.select((s) => s.llmProviders),
    );
    final models = reader.watch(sortedModelsProvider);
    final listed = models.value ?? const <ModelOption>[];
    final serving = reader.watch(modelProvidersProvider);
    final error = modelFieldError(
      choice: choice,
      role: role,
      loaded: models.hasValue,
      listed: listed,
      serving: serving,
      tr: tr,
    );
    String said(ModelChoice choice, String nothing) => modelFieldLabel(
      choice: choice,
      role: role,
      nullLabel: nothing,
      defaultOf: defaultOf,
      providers: providers,
      listed: listed,
      serving: serving,
      tr: tr,
    );
    final answers = standsFor.providerId != null || standsFor.modelId != null;
    final provider = serving.firstWhereOrNull(
      (p) => p.id == standsFor.providerId,
    );
    // The model itself, not its provider's Default entry.
    final model = said((
      providerId: standsFor.providerId,
      modelId:
          standsFor.modelId ??
          (provider == null ? null : defaultOf(provider.config)),
    ), tr.models.theAppDefault);
    final nullEntry = offLabel == null
        ? tr.models.nameDefault(name: tr.common.defaultLabel, fallback: model)
        // Who it goes to, which the user did not pick.
        : tr.models.nameDefault(
            name: tr.models.automatic,
            fallback: answers ? provider?.displayName ?? model : offLabel,
          );
    final unset = choice.providerId == null && choice.modelId == null;
    return ModelField._(
      label: error != null
          ? missingModelLabel.said(tr)
          : unset
          ? nullEntry
          : said(choice == modelOff ? _nothing : choice, offLabel ?? nullEntry),
      error: error,
      nullEntry: nullEntry,
      using: unset && answers ? tr.models.usingName(name: model) : null,
    );
  }

  static const ModelChoice _nothing = (providerId: null, modelId: null);

  final String label;
  final String? error;
  final String nullEntry;

  /// What the null entry stands for, while it is the one picked.
  final String? using;
}
