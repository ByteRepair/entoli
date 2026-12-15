import "../../../model/llm_provider.dart";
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
  OpenAiPlatformClient client(String? apiKey) =>
      OpenAiPlatformClient(baseUrl: baseUrl, apiKey: apiKey);

  /// As a `file` part, which OpenAI's own `/chat/completions` takes.
  @override
  bool get takesPdfs => true;

  /// The fast tier: every earlier GPT Image model has shut down.
  @override
  String get imageModel => "gpt-image-2.6-flare";

  /// The two OpenAI recommends first.
  @override
  List<String> get speechToSpeechVoices => const [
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
}
