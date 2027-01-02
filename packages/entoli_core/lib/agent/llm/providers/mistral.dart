import "package:http/http.dart" as http;

import "../../../model/l10n/translation.dart";
import "../../../model/llm_provider.dart";
import "../../../model/provider_logo.dart";
import "../../../model/provider_usage.dart";
import "../http_stream.dart";
import "../mistral_client.dart";
import "provider.dart";

/// Mistral's API, which a Le Chat Pro or Team plan answers too: the key made on
/// Mistral Vibe's page draws on the plan's allowance, then pay-as-you-go.
class MistralProvider extends OpenAiCompatibleProvider with OfferedByName {
  MistralProvider([LlmProviderConfig config = preset]) : super(config, _terms);

  static const preset = LlmProviderConfig(
    catalogId: "mistral",
    name: "Mistral",
    api: LlmApi.openai,
    baseUrl: "https://api.mistral.ai/v1",
    apiKeyEnv: "MISTRAL_API_KEY",
    // Mistral Large 4's alias; the `-latest` one still points at Large 3.
    defaultModelId: "mistral-large",
    defaultLightModelId: "mistral-small-latest",
  );

  static final _terms = PresetTerms(
    maker: "Mistral",
    prompts: PromptUse.trainedWhenFree,
    freeTier: Phrase((tr) => tr.catalog.onMistralsFreeExperimentPlan),
    policy: "https://legal.mistral.ai/terms/privacy-policy",
    keyUrl: "https://chat.mistral.ai/code/extensions",
  );

  @override
  ProviderLogo get logo => ProviderLogo.mistral;

  @override
  String get transcriptionModel => "voxtral-mini-latest";

  @override
  String get streamingTranscriptionModel =>
      "voxtral-mini-transcribe-realtime-2602";

  @override
  String get serviceName => "Mistral";

  @override
  Phrase get connectHint => Phrase((tr) => tr.catalog.useYourLeChatPlan);

  @override
  MistralClient client(String? apiKey) =>
      MistralClient(baseUrl: baseUrl, apiKey: apiKey);

  /// `/billing/budget`, documented though beta: the API's and Vibe's budgets
  /// for the billing period, each a size and a percentage of it spent.
  @override
  Future<List<ProviderUsage>> usage(
    String? apiKey, {
    http.Client? httpClient,
  }) async => usageOfBudget(
    await LlmProvider.getJson(
      under(baseUrl, "billing/budget"),
      headers: authOf(apiKey),
      httpClient: httpClient,
    ),
  );

  /// [json], `/billing/budget`'s answer: a budget in another currency is a
  /// share, one of no size is a plan without it, and the documented numbers may
  /// be strings, so both are read.
  static List<ProviderUsage> usageOfBudget(Map<String, dynamic> json) => [
    ?_budgetOf(Phrase((tr) => tr.catalog.apiBudget), json["api_budget"]),
    ?_budgetOf(Phrase((tr) => tr.catalog.vibeBudget), json["vibe_budget"]),
  ];

  static UsageWindow? _budgetOf(Phrase label, Object? budget) {
    if (budget is! Map<String, dynamic>) return null;
    final size = _number(budget["initial_budget"]);
    final percent = _number(budget["usage_percentage"]);
    if (size == null || percent == null || size <= 0) return null;
    final usd = budget["currency"] == "USD";
    final max = usd ? size : 1.0;
    return UsageWindow(
      label: label,
      used: max * percent / 100,
      max: max,
      unit: usd ? UsageUnit.usd : UsageUnit.share,
      resetsAt: isoTimeOf(budget["reset_at"]),
    );
  }

  static double? _number(Object? value) => switch (value) {
    num() => value.toDouble(),
    String() => double.tryParse(value),
    _ => null,
  };
}
