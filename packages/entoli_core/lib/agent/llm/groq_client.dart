import "../../model/l10n/translation.dart";
import "../../model/provider_usage.dart";
import "rate_limit_client.dart";

/// Groq through its OpenAI surface. Groq has no endpoint that says what is
/// spent; every reply carries it in documented `x-ratelimit-*` headers
/// instead: the requests a day and the tokens a minute.
class GroqClient extends RateLimitClient {
  GroqClient({required super.baseUrl, super.apiKey, super.httpClient});

  @override
  List<RateLimitHeader> get rateLimits => [
    RateLimitHeader(
      "requests",
      Phrase((tr) => tr.catalog.dailyRequests),
      UsageUnit.requests,
    ),
    RateLimitHeader(
      "tokens",
      Phrase((tr) => tr.catalog.tokensPerMinute),
      UsageUnit.tokens,
      pace: true,
    ),
  ];
}
