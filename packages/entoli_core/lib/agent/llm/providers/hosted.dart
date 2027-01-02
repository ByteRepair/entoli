import "package:http/http.dart" as http;

import "../../../model/default_models.dart";
import "../../../model/l10n/translation.dart";
import "../../../model/llm_provider.dart";
import "../../../model/provider_logo.dart";
import "../../../model/provider_usage.dart";
import "../groq_client.dart";
import "provider.dart";

/// The hosted providers that differ from the OpenAI shape by nothing but who
/// they are.

class GroqProvider extends OpenAiCompatibleProvider {
  const GroqProvider([LlmProviderConfig config = preset])
    : super(config, _terms);

  static const preset = LlmProviderConfig(
    catalogId: "groq",
    name: "Groq",
    api: LlmApi.openai,
    baseUrl: "https://api.groq.com/openai/v1",
    apiKeyEnv: "GROQ_API_KEY",
    defaultModelId: "openai/gpt-oss-120b",
    defaultLightModelId: "openai/gpt-oss-20b",
  );

  static const _terms = PresetTerms(
    maker: "Groq",
    prompts: PromptUse.notTrained,
    policy: "https://groq.com/privacy-policy",
    keyUrl: "https://console.groq.com/keys",
  );

  @override
  ProviderLogo get logo => ProviderLogo.groq;

  @override
  String get transcriptionModel => "whisper-large-v3-turbo";

  /// One that keeps what its replies say of the allowance: Groq says it on
  /// nothing else.
  @override
  GroqClient client(String? apiKey) =>
      GroqClient(baseUrl: baseUrl, apiKey: apiKey);
}

// shortcut: not known to keep a model list behind the key; its light default
// is free, so the completion costs nothing.
class ZaiProvider extends OpenAiCompatibleProvider with ChecksKeyByCompletion {
  ZaiProvider([LlmProviderConfig config = preset]) : super(config, _terms);

  static const preset = LlmProviderConfig(
    catalogId: "zai",
    name: "Z.ai",
    api: LlmApi.openai,
    baseUrl: "https://api.z.ai/api/paas/v4",
    apiKeyEnv: "ZAI_API_KEY",
    // The free ones, so the preset costs nothing until the user picks otherwise.
    defaultModelId: "glm-4.7-flash",
    defaultLightModelId: "glm-4.5-flash",
  );

  static final _terms = PresetTerms(
    maker: "Z.ai",
    prompts: PromptUse.unstated,
    freeTier: Phrase((tr) => tr.catalog.theGlmFlashModelsAre),
    policy: "https://docs.z.ai/legal-agreement/privacy-policy",
    keyUrl: "https://z.ai/manage-apikey/apikey-list",
  );

  @override
  ProviderLogo get logo => ProviderLogo.zai;
}

// shortcut: not known to keep a model list behind the key.
class OllamaCloudProvider extends OpenAiCompatibleProvider
    with ChecksKeyByCompletion, OfferedByName, OllamaCompat {
  const OllamaCloudProvider([LlmProviderConfig config = preset])
    : super(config, _terms);

  static const preset = LlmProviderConfig(
    catalogId: "ollama-cloud",
    name: "Ollama Cloud",
    api: LlmApi.openai,
    // The same OpenAI-compatible surface the local server exposes, hosted.
    baseUrl: "https://ollama.com/v1",
    apiKeyEnv: "OLLAMA_API_KEY",
    defaultModelId: "deepseek-v4.1-flash:1214",
    defaultLightModelId: "gemma4:31b",
  );

  /// What a paid plan's allowance buys: the newest flagship. The free plan's
  /// small allowance keeps the preset's cheap default.
  static const _flagshipModelId = "glm-5.4";

  /// The cheapest allowance the paid plans sell, $60 on Pro ($300 Max, $1000
  /// Team). `/api/balance` names no plan, so the allowance is the only thing
  /// that says one is there.
  static const _paidAllowance = 60.0;

  static const _terms = PresetTerms(
    maker: "Ollama",
    prompts: PromptUse.notTrained,
    policy: "https://ollama.com/privacy",
    keyUrl: "https://ollama.com/settings/keys",
  );

  @override
  ProviderLogo get logo => ProviderLogo.ollama;

  @override
  String get serviceName => "Ollama Cloud";

  @override
  Phrase get connectHint => Phrase((tr) => tr.catalog.openModelsRunOnline);

  /// `/api/balance`, documented: the plan's monthly credits and what was
  /// bought on top, both in dollars; an older plan answers with its session and
  /// weekly limits instead.
  @override
  Future<List<ProviderUsage>> usage(
    String? apiKey, {
    http.Client? httpClient,
  }) async => usageOf(await _balance(apiKey, httpClient));

  /// Asked once per plan check: a balance that will not answer throws, which
  /// keeps what was recorded before, while a free allowance answers an empty
  /// [ModelDefaults] so a plan that stopped paying loses the flagship.
  @override
  Future<ModelDefaults?> askDefaultModels(
    String? apiKey, {
    http.Client? httpClient,
  }) async {
    final allowance = _allowanceOf(await _balance(apiKey, httpClient));
    if (allowance == null || allowance < _paidAllowance) {
      return const ModelDefaults();
    }
    return const ModelDefaults(chat: _flagshipModelId);
  }

  Future<Map<String, dynamic>> _balance(
    String? apiKey,
    http.Client? httpClient,
  ) => LlmProvider.getJson(
    baseUrl.resolve("/api/balance"),
    headers: authOf(apiKey),
    httpClient: httpClient,
  );

  /// The monthly credits a plan allows, in dollars, off [/api/balance]'s
  /// answer; null for a plan from before credits, whichever limits it gives
  /// instead.
  static double? _allowanceOf(Map<String, dynamic> json) {
    final included = json["included"];
    return included is Map && included["allowance_usd"] is num
        ? (included["allowance_usd"] as num).toDouble()
        : null;
  }

  /// [json], `/api/balance`'s answer, as what it says is spent and left; the
  /// included credits are an allowance, the purchased ones a balance left out
  /// when there are none.
  static List<ProviderUsage> usageOf(Map<String, dynamic> json) {
    final included = json["included"];
    final purchased = json["purchased"];
    return [
      if (included case {
        "balance_usd": final num left,
        "allowance_usd": final num allowance,
      })
        UsageWindow(
          label: Phrase((tr) => tr.catalog.monthlyCredits),
          used: (allowance - left).toDouble(),
          max: allowance.toDouble(),
          unit: UsageUnit.usd,
          resetsAt: isoTimeOf((included["period"] as Map?)?["until"]),
        )
      else if (included is Map<String, dynamic>)
        for (final (key, label) in <(String, Phrase)>[
          ("session", Phrase((tr) => tr.catalog.session)),
          ("weekly", Phrase((tr) => tr.model.weekly)),
        ])
          if (included[key]
              case {"remaining_percent": final num remaining} && final limit)
            UsageWindow(
              label: label,
              used: (100 - remaining) / 100,
              max: 1,
              unit: UsageUnit.share,
              resetsAt: isoTimeOf(limit["resets_at"]),
            ),
      if (purchased case {"balance_usd": final num left} when left > 0)
        CreditBalance(
          label: Phrase((tr) => tr.catalog.purchasedCredits),
          usd: left.toDouble(),
        ),
    ];
  }
}
