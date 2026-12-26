import "../../../model/model_info.dart";
import "../../../model/llm_provider.dart";
import "../../../model/provider_logo.dart";
import "../openai_platform_client.dart";
import "provider.dart";

class OpenAiProvider extends OpenAiCompatibleProvider {
  const OpenAiProvider([LlmProviderConfig config = preset])
    : super(config, _terms);

  static const preset = LlmProviderConfig(
    catalogId: "openai",
    name: "OpenAI",
    api: LlmApi.openai,
    baseUrl: "https://api.openai.com/v1",
    apiKeyEnv: "OPENAI_API_KEY",
    defaultModelId: "gpt-5.6-terra",
    defaultLightModelId: "gpt-5.6-luna",
  );

  static const _terms = PresetTerms(
    maker: "OpenAI",
    prompts: PromptUse.notTrainedUnlessOptedIn,
    policy: "https://openai.com/enterprise-privacy",
    keyUrl: "https://platform.openai.com/api-keys",
  );

  @override
  ProviderLogo get logo => ProviderLogo.openai;

  @override
  OpenAiPlatformClient client(String? apiKey) =>
      OpenAiPlatformClient(baseUrl: baseUrl, apiKey: apiKey);

  /// As a `file` part, which OpenAI's own `/chat/completions` takes.
  @override
  bool get takesPdfs => true;

  /// Its audio chat models take and make speech too, over chat completions;
  /// only the realtime ones answer a call.
  @override
  bool converses(String id, ModelInfo? info) =>
      id.contains("realtime") && (info?.converses ?? true);

  @override
  String get transcriptionModel => "gpt-transcribe";

  @override
  String get streamingTranscriptionModel => "gpt-live-transcribe";

  @override
  String get liveModel => "gpt-realtime-2.1";

  // No speech model: those its speech endpoint serves are being retired.

  @override
  List<String> get speechVoices => const [
    "marin",
    "cedar",
    "alloy",
    "ash",
    "ballad",
    "coral",
    "echo",
    "fable",
    "nova",
    "onyx",
    "sage",
    "shimmer",
    "verse",
  ];

  @override
  List<String> get liveVoices => const [
    "marin",
    "cedar",
    "alloy",
    "ash",
    "ballad",
    "coral",
    "echo",
    "sage",
    "shimmer",
    "verse",
  ];

  /// The fast tier: every earlier GPT Image model has shut down.
  @override
  String get imageModel => "gpt-image-2.6-flare";
}
