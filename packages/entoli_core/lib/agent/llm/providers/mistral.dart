import "package:http/http.dart" as http;

import "../../../model/llm_provider.dart";
import "../../../model/provider_usage.dart";
import "../http_stream.dart";
import "../mistral_client.dart";
import "provider.dart";

/// Mistral's API, which a Le Chat Pro or Team plan answers too: the key made
/// on Mistral Vibe's page draws on the plan's allowance, and past it on the
/// account's pay-as-you-go, the same key an API account makes.
class MistralProvider extends OpenAiCompatibleProvider with OfferedByName {
  const MistralProvider([LlmProviderConfig config = preset])
    : super(config, _terms);

  static const preset = LlmProviderConfig(
    catalogId: "mistral",
    name: "Mistral",
    api: LlmApi.openai,
    baseUrl: "https://api.mistral.ai/v1",
    apiKeyEnv: "MISTRAL_API_KEY",
    defaultModelId: "mistral-large-latest",
    defaultLightModelId: "mistral-small-latest",
  );

  static const _terms = PresetTerms(
    maker: "Mistral",
    prompts: PromptUse.trainedWhenFree,
    freeTier:
        "On Mistral's free Experiment plan your prompts may be used to train "
        "its models. A paid plan, or a Le Chat Pro or Team key, is not used "
        "this way.",
    policy: "https://legal.mistral.ai/terms/privacy-policy",
    keyUrl: "https://chat.mistral.ai/code/extensions",
  );

  @override
  String get serviceName => "Mistral Le Chat";

  @override
  String get connectHint =>
      "Use your Le Chat plan, with a key from Mistral Vibe.";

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

  /// [json], `/billing/budget`'s answer. A budget in another currency than
  /// dollars is a share, the unit having no euros. One of no size is a plan
  /// without that budget, not one all spent. The documented examples write
  /// the numbers as strings, so both are read.
  static List<ProviderUsage> usageOfBudget(Map<String, dynamic> json) => [
    ?_budgetOf("API budget", json["api_budget"]),
    ?_budgetOf("Vibe budget", json["vibe_budget"]),
  ];

  static UsageWindow? _budgetOf(String label, Object? budget) {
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
