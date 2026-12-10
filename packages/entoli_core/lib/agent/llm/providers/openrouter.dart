import "package:clock/clock.dart";
import "package:http/http.dart" as http;

import "../../../model/l10n/translation.dart";
import "../../../model/llm_provider.dart";
import "../../../model/provider_usage.dart";
import "../http_stream.dart";
import "provider.dart";

class OpenRouterProvider extends OpenAiCompatibleProvider {
  const OpenRouterProvider([LlmProviderConfig config = preset])
    : super(config, _terms);

  static const preset = LlmProviderConfig(
    catalogId: "openrouter",
    name: "OpenRouter",
    api: LlmApi.openai,
    baseUrl: "https://openrouter.ai/api/v1",
    apiKeyEnv: "OPENROUTER_API_KEY",
    defaultModelId: "z-ai/glm-5.3-flash",
    defaultLightModelId: "nvidia/nemotron-3-nano-30b-a3b",
  );

  static const _terms = PresetTerms(
    maker: "OpenRouter",
    prompts: PromptUse.dependsOnRoute,
    policy: "https://openrouter.ai/privacy",
    keyUrl: "https://openrouter.ai/settings/keys",
  );

  @override
  String get imageModel => "google/gemini-3.1-flash-lite-image";

  /// `/key` describes the key it is asked with; the model list is public.
  @override
  String get keyCheckPath => "key";

  /// The key's spending cap, from the same `/key`: its documented answer
  /// says how much of the cap is left and which period it resets over. A key
  /// with no cap has no allowance to show.
  @override
  Future<List<ProviderUsage>> usage(
    String? apiKey, {
    http.Client? httpClient,
  }) async {
    final json = await LlmProvider.getJson(
      under(baseUrl, "key"),
      headers: authOf(apiKey),
      httpClient: httpClient,
    );
    return usageOfKey(json, clock.now());
  }

  /// [json], `/key`'s answer, as the cap it describes at [now].
  static List<ProviderUsage> usageOfKey(
    Map<String, dynamic> json,
    DateTime now,
  ) {
    final data = json["data"];
    if (data is! Map<String, dynamic>) return const [];
    final limit = (data["limit"] as num?)?.toDouble();
    if (limit == null) return const [];
    final remaining = (data["limit_remaining"] as num?)?.toDouble() ?? limit;
    final period = OpenRouterPeriod.values.asNameMap()[data["limit_reset"]];
    return [
      UsageWindow(
        label: period?.label ?? Phrase((tr) => tr.catalog.creditLimit),
        used: limit - remaining,
        max: limit,
        unit: UsageUnit.usd,
        resetsAt: period?.nextAfter(now),
      ),
    ];
  }
}

/// A period OpenRouter resets a key's cap over, by the name `limit_reset`
/// gives it. Its periods are UTC's: a day from midnight, a week from Monday,
/// a month from the first.
enum OpenRouterPeriod {
  daily,
  weekly,
  monthly;

  Phrase get label => Phrase(
    (tr) => switch (this) {
      OpenRouterPeriod.daily => tr.model.daily,
      OpenRouterPeriod.weekly => tr.model.weekly,
      OpenRouterPeriod.monthly => tr.model.monthly,
    },
  );

  /// When a cap over this period starts again after [now].
  DateTime nextAfter(DateTime now) {
    final utc = now.toUtc();
    final midnight = DateTime.utc(utc.year, utc.month, utc.day);
    return switch (this) {
      daily => midnight.add(const Duration(days: 1)),
      weekly => midnight.add(Duration(days: 8 - utc.weekday)),
      monthly => DateTime.utc(utc.year, utc.month + 1),
    };
  }
}
