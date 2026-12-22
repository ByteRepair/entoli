import "package:entoli_core/model/l10n/translation.dart";
import "package:flutter/foundation.dart";
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/local_llm.dart";
import "package:entoli_core/model/local_model.dart";
import "package:entoli_core/model/model_budget.dart";
import "package:entoli_core/model/local_model_store.dart";
import "package:entoli_core/agent/llm/llm_client.dart";

import "local_client.dart";
import "local_instance.dart";
import "prompt_cache.dart";
import "residency.dart";
export "local_instance.dart" show LocalControl, LocalOptions;

/// What runs downloaded models on this device: the models it offers, where it
/// keeps them, what is loaded, and how a request reaches one. One per platform,
/// chosen in `core/platform/`; the On-device page draws [catalog] and
/// [controls], and the on-device provider hands requests to [client].
abstract class LocalEngine {
  const LocalEngine();

  bool get available => true;

  /// Whether a build of this platform should have carried an engine and did
  /// not, which the On-device page says rather than leaving the section out.
  bool get missingFromBuild => false;

  List<LocalModel> get catalog;

  /// What the device measured at launch: [budget]'s source, and the whole the
  /// memory bar is drawn over — fixed, since live headroom shrinks by
  /// whatever a model takes, which would shrink the bar under it.
  DeviceMemory? get launch => null;

  /// What this device can give a model, which narrows what it [offers].
  ModelBudget get budget => launch?.budget ?? const ModelBudget.unknown();

  bool offers(LocalModel model) => budget.fits(model);

  /// What the device reports right now, the readings shown under the bar;
  /// null where it reports nothing.
  Future<DeviceMemory?> deviceMemory() async => null;

  LocalModelStore get store;

  Set<LocalControl> get controls;

  /// What is loaded and how far each one has got, least recently served first.
  ValueListenable<List<LocalLlmState>> get running;

  /// [modelId], loaded under [options] if it is not already; what a turn and
  /// the prefill reach a model through.
  Future<LocalInstance> serve(String modelId, LocalOptions options);

  PromptCache? get prompts => null;

  Future<void> stop(String modelId);

  /// How much conversation [modelId] has room for here under [settings]: the
  /// device's limit on the chat's window. Null where it is not on disk.
  int? contextOf(String modelId, AppSettings settings) => null;

  /// What [modelId] takes up while loaded; null where it is not, or its
  /// runtime cannot say.
  Future<LocalUsage?> usage(String modelId) async => null;

  /// What the loaded models take up together, in bytes, where that is more
  /// than the rows added up — one process they share, whose runtime and
  /// caches no row counts. Null where the rows are the whole.
  Future<int?> footprint() async => null;

  Future<void> stopAll();

  /// One client over every model this engine runs; [settings] is read per
  /// request, so a change reaches the next turn.
  LlmClient client(AppSettings Function() settings);

  /// The ids of every model on disk, not loaded ones: asking for one is what
  /// loads it.
  List<String> get installed => [
    for (final model in store.downloadedSync()) model.id,
  ];

  String nameOf(String modelId) =>
      store.downloadedOfSync(modelId)?.name ??
      catalog.where((m) => m.id == modelId).firstOrNull?.name ??
      modelId;

  /// The accelerators a model may be put on, or null where there is no choice
  /// to offer.
  Future<List<LocalDevice>>? devices() => null;

  /// The most cores worth offering, or null where cores are not this
  /// engine's to choose.
  int? get maxThreads => null;

  /// How a link the user typed becomes a model to download, or null where this
  /// engine takes none — which is also what hides Add model.
  LocalModel Function(ModelLink link)? get fromLink => null;
}

/// What the device has for models, measured: [total] is what the [budget] is
/// a share of, and [readings] are the measures [total] was made from, each
/// named.
class DeviceMemory {
  const DeviceMemory({
    required this.total,
    required this.budget,
    required this.readings,
  });

  final int total;
  final ModelBudget budget;
  final List<({Phrase label, int bytes})> readings;

  @override
  bool operator ==(Object other) =>
      other is DeviceMemory &&
      other.total == total &&
      other.budget.bytes == budget.bytes &&
      listEquals(other.readings, readings);

  @override
  int get hashCode =>
      Object.hash(total, budget.bytes, Object.hashAll(readings));
}

/// What the Add model page asks for.
typedef ModelLink = ({
  String url,
  String id,
  String name,
  String? parameters,
  String? licence,
  String? sha256,
});

/// An engine over a [LocalRuntime]: everything an engine does but load a model
/// — which models are resident, the turn, the prompt cache — written once, so
/// llama.cpp and MLX differ only in their runtime. See "The engine" in
/// `packages/entoli_app/lib/data/local/AGENTS.md`.
abstract class RuntimeEngine extends LocalEngine {
  RuntimeEngine(
    this.runtime,
    this.store, {
    this.prompts,
    this.launch,
    this.memory,
  }) : residency = Residency(runtime, store);

  final LocalRuntime runtime;

  @override
  final DeviceMemory? launch;

  /// Where [deviceMemory] is read from; null where the platform says nothing.
  final Future<DeviceMemory?> Function()? memory;

  @override
  Future<DeviceMemory?> deviceMemory() async => memory?.call();

  @override
  final LocalModelStore store;

  @override
  final PromptCache? prompts;

  final Residency residency;

  @override
  Set<LocalControl> get controls => runtime.controls;

  @override
  bool offers(LocalModel model) => runtime.offers(model, budget);

  @override
  ValueListenable<List<LocalLlmState>> get running => residency.running;

  @override
  Future<LocalInstance> serve(String modelId, LocalOptions options) =>
      residency.serve(modelId, options);

  @override
  Future<void> stop(String modelId) => residency.stop(modelId);

  @override
  int? contextOf(String modelId, AppSettings settings) {
    final model = store.downloadedOfSync(modelId);
    if (model == null) return null;
    final plan = runtime.plan(model, LocalOptions.fromSettings(settings));
    // A window of nothing is no answer.
    return plan.refusal == null ? plan.contextLength : null;
  }

  @override
  Future<LocalUsage?> usage(String modelId) async =>
      residency.instanceOf(modelId)?.usage();

  @override
  Future<void> stopAll() => residency.stopAll();

  @override
  LlmClient client(AppSettings Function() settings) => LocalClient(
    residency,
    () => LocalOptions.fromSettings(settings()),
    prompts: prompts,
  );

  @override
  Future<List<LocalDevice>>? devices() => runtime.devices();

  @override
  int? get maxThreads => runtime.maxThreads;
}

/// No engine: a platform with none, and a build that carried none.
class NoLocalEngine extends LocalEngine {
  const NoLocalEngine({this.missingFromBuild = false});

  @override
  final bool missingFromBuild;

  @override
  bool get available => false;

  @override
  List<LocalModel> get catalog => const [];

  @override
  LocalModelStore get store => const UnavailableLocalModelStore();

  @override
  Set<LocalControl> get controls => const {};

  @override
  ValueListenable<List<LocalLlmState>> get running => _none;

  static final _none = ValueNotifier(const <LocalLlmState>[]);

  @override
  Future<LocalInstance> serve(String modelId, LocalOptions options) =>
      Future.error(
        const LocalLlmFailure("This build runs no on-device models."),
      );

  @override
  Future<void> stop(String modelId) async {}

  @override
  Future<void> stopAll() async {}

  @override
  LlmClient client(AppSettings Function() settings) => const _NoClient();
}

class _NoClient implements LlmClient {
  const _NoClient();

  @override
  Stream<LlmChunk> stream(
    List<LlmMessage> messages, {
    required String model,
    List<LlmTool> tools = const [],
    double? temperature,
    String? reasoningEffort,
    LlmOutputLimit outputLimit = const LlmOutputLimit(),
  }) =>
      Stream.error(const LlmException("This build runs no on-device models."));

  @override
  void close() {}
}
