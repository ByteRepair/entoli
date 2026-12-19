import "../../../model/l10n/translation.dart";
import "../../../model/llm_provider.dart";
import "../../../model/model_capability.dart";
import "../../../model/model_info.dart";
import "../../../model/model_registry.dart";
import "../gemini_client.dart";
import "../hosted_models.dart";
import "../openai_client.dart";
import "provider.dart";

class GoogleProvider extends OpenAiCompatibleProvider {
  GoogleProvider([LlmProviderConfig config = preset]) : super(config, _terms);

  static const preset = LlmProviderConfig(
    catalogId: "google",
    name: "Google Gemini",
    api: LlmApi.openai,
    // Gemini's OpenAI-compatible surface, not its native one.
    baseUrl: "https://generativelanguage.googleapis.com/v1beta/openai",
    apiKeyEnv: "GEMINI_API_KEY",
    // Lite for both: the free tier refuses Flash.
    defaultModelId: "gemini-flash-lite-latest",
    defaultLightModelId: "gemini-flash-lite-latest",
  );

  static final _terms = PresetTerms(
    maker: "Google",
    prompts: PromptUse.trainedWhenFree,
    freeTier: Phrase((tr) => tr.catalog.onGooglesFreeTierYour),
    policy: "https://ai.google.dev/gemini-api/terms",
    keyUrl: "https://aistudio.google.com/apikey",
  );

  @override
  Set<String> get retiredModels => const {"gemini-2.5-flash"};

  @override
  OpenAiClient client(String? apiKey) =>
      GeminiClient(baseUrl: baseUrl, apiKey: apiKey);

  /// What hears here is not what models.dev says transcribes. Its one Gemini
  /// that takes audio and writes text is a Live API model, which answers a
  /// socket rather than a request; while every Gemini text model hears audio
  /// in an ordinary request, which models.dev does not list. So the listening
  /// half is offered on those — not Live, not an embedding, not an image
  /// maker — and one models.dev does not describe is taken to hear, as any
  /// undescribed pick is taken to be what it was picked for.
  @override
  bool transcribes(String id, ModelInfo? info) =>
      !id.contains("-live") &&
      (info == null ||
          info.talks &&
              !info.makesImages &&
              id.startsWith("gemini-") &&
              !id.contains("embedding"));

  /// A chat model, asked to write down what it hears. Named rather than
  /// `gemini-flash-lite-latest`, which Google has answered audio with a 404 on.
  @override
  String get transcriptionModel => "gemini-3.5-flash-lite";

  @override
  String get streamingTranscriptionModel => "gemini-transcribe-live-1";

  @override
  String get speechModel => "gemini-3.8-flash-lite-tts";

  @override
  List<String> get speechVoices => const [
    "Kore",
    "Zephyr",
    "Puck",
    "Charon",
    "Fenrir",
    "Leda",
    "Orus",
    "Aoede",
    "Callirrhoe",
    "Autonoe",
    "Enceladus",
    "Iapetus",
    "Umbriel",
    "Algieba",
    "Despina",
    "Erinome",
    "Algenib",
    "Rasalgethi",
    "Laomedeia",
    "Achernar",
    "Alnilam",
    "Schedar",
    "Gacrux",
    "Pulcherrima",
    "Achird",
    "Zubenelgenubi",
    "Vindemiatrix",
    "Sadachbia",
    "Sadaltager",
    "Sulafat",
  ];

  /// The Live API's models that answer aloud, which [GeminiClient] holds a
  /// conversation with: one that translates is Live too, and writes.
  @override
  bool converses(String id, ModelInfo? info) =>
      id.contains("-live") && (info?.converses ?? true);

  /// The same Live models take video frames beside the audio.
  @override
  List<Model> serve(String id, ModelInfo? info, ModelHost host) => [
    ...super.serve(id, info, host),
    if (converses(id, info))
      HostedDesktopVideoModel(
        (providerId: this.id, modelId: id),
        info ?? ModelInfo(id: id),
        (devices) => LiveVideoLink(
          model: id,
          endpoint: (host.client() as GeminiClient).liveEndpoint,
          devices: devices,
        ),
      ),
  ];

  @override
  String get liveModel => "gemini-4-live";

  @override
  String get desktopVideoModel => liveModel;

  @override
  List<String> get liveVoices => speechVoices;

  /// Google answers a key it does not know with 400, not 401.
  @override
  Set<int> get refusingStatuses => const {400, 401, 403};

  /// The cheapest Gemini that draws, asked natively by [GeminiClient].
  @override
  String get imageModel => "gemini-3.1-flash-lite-image";
}
