import "../../model/l10n/translation.dart";
import "../../model/provider_usage.dart";
import "rate_limit_client.dart";

/// OpenAI's own API, whose documented `x-ratelimit-*` reply headers carry the
/// requests and tokens a minute; its spend is in usage reports that want an
/// admin key.
class OpenAiPlatformClient extends RateLimitClient {
  OpenAiPlatformClient({
    required super.baseUrl,
    super.apiKey,
    super.httpClient,
  });

  /// OpenAI renamed the field, and its reasoning models refuse the old one.
  @override
  String get maxTokensField => "max_completion_tokens";

  @override
  List<RateLimitHeader> get rateLimits => [
    RateLimitHeader(
      "requests",
      Phrase((tr) => tr.catalog.requestsPerMinute),
      UsageUnit.requests,
      pace: true,
    ),
    RateLimitHeader(
      "tokens",
      Phrase((tr) => tr.catalog.tokensPerMinute),
      UsageUnit.tokens,
      pace: true,
    ),
    RateLimitHeader(
      "project-tokens",
      Phrase((tr) => tr.catalog.projectTokensPerMinute),
      UsageUnit.tokens,
      pace: true,
    ),
  ];
}
