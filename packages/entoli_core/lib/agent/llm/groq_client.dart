import "../../model/l10n/phrases.dart";
import "../../model/provider_usage.dart";
import "rate_limit_client.dart";

/// Groq through its OpenAI surface. Groq has no endpoint that says what is
/// spent; every reply carries it in documented `x-ratelimit-*` headers
/// instead: the requests a day and the tokens a minute.
class GroqClient extends RateLimitClient {
  GroqClient({required super.baseUrl, super.apiKey, super.httpClient});

  @override
  List<RateLimitHeader> get rateLimits => const [
    RateLimitHeader(
      "requests",
      CatalogPhrase.dailyRequests,
      UsageUnit.requests,
    ),
    RateLimitHeader(
      "tokens",
      CatalogPhrase.tokensPerMinute,
      UsageUnit.tokens,
      pace: true,
    ),
  ];
}
