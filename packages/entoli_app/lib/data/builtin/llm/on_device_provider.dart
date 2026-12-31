import "package:collection/collection.dart";
import "package:http/http.dart" as http;
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/local_llm.dart" show onDeviceConfig;
import "package:entoli_core/model/local_model.dart" show localProviderId;
import "package:entoli_core/model/model_capability.dart";
import "package:entoli_core/model/model_registry.dart";
import "package:entoli_core/model/provider_logo.dart";
import "package:entoli_core/model/voice.dart";
import "package:entoli_core/model/voice_model.dart";
import "package:entoli_core/agent/llm/hosted_models.dart";
import "package:entoli_core/agent/llm/llm_client.dart";
import "package:entoli_core/agent/llm/providers/provider.dart";

import "../../local/local_engine.dart";

/// Every model on this device as one provider, an entry the user never
/// configures: downloaded text models run by the platform's [LocalEngine], and
/// voice models run by [Voice]. No key reaches it.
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
  final List<VoiceModel> Function() voices;

  @override
  ProviderLogo get logo => ProviderLogo.onDevice;

  @override
  LlmClient client(String? apiKey) => _engine.client(_settings);

  /// Its own picks, where Settings has nothing to say: the catalog's first
  /// downloaded model, then one added by link; a voice's next is one the
  /// catalog no longer offers, and its last the system's engine.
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
    final here = voices().whereType<T>().map((m) => m.id).toList();
    // Dropped models best-first, as the legacy list orders them.
    final ranked = [...catalog, ...legacyVoiceModels].map((m) => m.id);
    return ranked.firstWhereOrNull(here.contains) ?? here.firstOrNull;
  }

  /// The text models alone, which are what a chat lists. Answered from what is
  /// on disk rather than by asking the engine, since asking would mean loading
  /// one.
  @override
  Future<List<ServerModel>> describeModels(
    String? apiKey, {
    http.Client? httpClient,
  }) async => [for (final id in _engine.installed) ServerModel(id)];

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

  /// [info] from models.dev says nothing here: a chat model is what
  /// [modelInfo] says, the window this device runs it with.
  @override
  List<Model> serve(String id, ModelInfo? info, ModelHost host) {
    final chat = modelInfo(id);
    final ref = (providerId: localProviderId, modelId: id);
    final voice = voices().firstWhereOrNull((m) => m.id == id);
    return [
      if (chat != null) hostedChat(ref, chat, host),
      if (voice is RecognitionModel) OnDeviceTranscriptionModel(ref, voice),
      if (voice is SpeechModel) OnDeviceSynthesisModel(ref, voice),
    ];
  }

  @override
  Iterable<Model> offered(ModelCatalog catalog, ModelHost host) => [
    for (final id in {..._engine.installed, for (final m in voices()) m.id})
      ...serve(id, null, host),
  ];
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
  VoiceLanguageChoice get voiceLanguages => model.voiceLanguages;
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
  VoiceLanguageChoice get voiceLanguages => model.voiceLanguages;

  @override
  bool get namesVoices => false;

  @override
  List<String> get voices => const [];

  @override
  int get speakers => model.isNative ? 0 : model.speakers;

  @override
  List<String> get speakerNames =>
      speakers == 0 ? const [] : model.speakerNames;
}
