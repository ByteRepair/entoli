import "package:collection/collection.dart";
import "package:http/http.dart" as http;
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/local_llm.dart" show onDeviceConfig;
import "package:entoli_core/model/local_model.dart" show localProviderId;
import "package:entoli_core/model/model_capability.dart";
import "package:entoli_core/model/model_registry.dart";
import "package:entoli_core/model/voice.dart";
import "package:entoli_core/model/voice_model.dart";
import "package:entoli_core/agent/llm/hosted_models.dart";
import "package:entoli_core/agent/llm/llm_client.dart";
import "package:entoli_core/agent/llm/providers/provider.dart";

import "../../local/local_engine.dart";

/// Every model on this device as one provider, an entry the user never
/// configures: the downloaded text models, run by the platform's
/// [LocalEngine], and the voice models, run by the platform's [Voice]. No key
/// reaches it.
///
/// Always there, with nothing in it until something is downloaded — an empty
/// provider is in no picker, so nothing has to keep it out of one.
class OnDeviceProvider extends LlmProvider with KeyFree {
  const OnDeviceProvider(
    this._engine,
    this._settings, {
    required this.texts,
    required this.voices,
  }) : super(onDeviceConfig);

  final LocalEngine _engine;
  final AppSettings Function() _settings;

  /// The text models downloaded, and the voice models usable here: downloaded,
  /// or a system engine the device has. Read when asked, since a download
  /// lands while this is held, and from what is known rather than the disk,
  /// since every read of the settings asks.
  final Set<String> Function() texts;
  final Set<String> Function() voices;

  @override
  LlmClient client(String? apiKey) => _engine.client(_settings);

  /// Its own picks, where Settings has nothing to say: the catalog's first
  /// model that is downloaded, then one added by link, which is in no catalog.
  /// A voice's last choice is the system's engine, which is in no catalog
  /// either.
  @override
  String? get chatModel {
    final here = texts();
    return _engine.catalog.map((m) => m.id).firstWhereOrNull(here.contains) ??
        here.minOrNull;
  }

  @override
  String? get lightModel => chatModel;

  @override
  String? get transcriptionModel =>
      _firstVoice<RecognitionModel>(recognitionModels);

  @override
  String? get speechModel => _firstVoice<SpeechModel>(speechModels);

  String? _firstVoice<T extends VoiceModel>(List<T> catalog) {
    final here = voices();
    return catalog.map((m) => m.id).firstWhereOrNull(here.contains) ??
        here.firstWhereOrNull((id) => voiceModelById(id) is T);
  }

  /// The text models alone, which are what a chat lists. Answered from what is
  /// on disk rather than by asking the engine, since asking would mean loading
  /// one.
  @override
  Future<List<String>> listModels(
    String? apiKey, {
    http.Client? httpClient,
  }) async => _engine.installed;

  /// What it has is on the disk, not in models.dev: a downloaded model's
  /// window is what this device has room for, which is what the chat compacts
  /// against.
  @override
  ModelInfo? modelInfo(String? modelId) {
    if (modelId == null || _engine.store.downloadedOfSync(modelId) == null) {
      return null;
    }
    return ModelInfo(
      id: modelId,
      toolCall: true,
      context: _engine.contextOf(modelId, _settings()),
    );
  }

  /// [info] from models.dev says nothing here, and an id it has not got is
  /// nothing at all. Without a chat model's window, which only [modelInfo]
  /// works out: that plans the model, and this is asked on every read of the
  /// settings.
  @override
  List<Model> serve(String id, ModelInfo? info, ModelHost host) => _serve(
    id,
    host,
    _engine.store.downloadedOfSync(id) == null
        ? null
        : ModelInfo(id: id, toolCall: true),
  );

  /// With each chat model's window, which the catalog page shows.
  @override
  Iterable<Model> offered(ModelCatalog catalog, ModelHost host) => [
    for (final id in {..._engine.installed, ...voices()})
      ..._serve(id, host, modelInfo(id)),
  ];

  List<Model> _serve(String id, ModelHost host, ModelInfo? chat) {
    final ref = (providerId: localProviderId, modelId: id);
    final voice = voices().contains(id) ? voiceModelById(id) : null;
    return [
      if (chat != null) HostedChatModel(ref, chat, host.client),
      if (voice is RecognitionModel) OnDeviceTranscriptionModel(ref, voice),
      if (voice is SpeechModel) OnDeviceSynthesisModel(ref, voice),
    ];
  }
}

/// A voice model on the device, as the platform's [Voice] runs it.
class OnDeviceTranscriptionModel implements TranscriptionModel {
  const OnDeviceTranscriptionModel(this.ref, this.model);

  @override
  final ModelRef ref;
  final RecognitionModel model;

  @override
  ModelInfo get info => ModelInfo(
    id: model.id,
    name: model.name,
    talks: false,
    transcribes: true,
  );

  @override
  Hearing hearing({String? Function()? context}) => HearOnDevice(model);

  @override
  bool get systemEngine => model.isNative;
}

class OnDeviceSynthesisModel implements SynthesisModel {
  const OnDeviceSynthesisModel(this.ref, this.model);

  @override
  final ModelRef ref;
  final SpeechModel model;

  @override
  ModelInfo get info =>
      ModelInfo(id: model.id, name: model.name, talks: false, speaks: true);

  /// A hosted provider's voice means nothing here: which of the model's
  /// speakers reads is its own setting.
  @override
  Speaking speaking({String? voice}) => SpeakOnDevice(model);

  @override
  bool get systemEngine => model.isNative;

  @override
  bool get namesVoices => false;

  @override
  List<String> get voices => const [];

  @override
  int get speakers => model.isNative ? 0 : model.speakers;
}
