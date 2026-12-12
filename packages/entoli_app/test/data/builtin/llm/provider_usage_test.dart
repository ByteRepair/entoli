import "dart:convert";

import "package:entoli_app/core/l10n/translation.dart";
import "package:clock/clock.dart";
import "package:entoli_core/model/l10n/translation.dart";
import "package:flutter_test/flutter_test.dart";
import "package:http/http.dart" as http;
import "package:http/testing.dart";
import "package:entoli_core/agent/llm/groq_client.dart";
import "package:entoli_core/agent/llm/llm_client.dart";
import "package:entoli_core/agent/llm/openai_platform_client.dart";
import "package:entoli_app/data/builtin/llm/providers/presets.dart";
import "package:entoli_core/agent/llm/rate_limit_client.dart";
import "package:entoli_core/model/provider_usage.dart";
import "package:entoli_app/app/provider_usage_words.dart";

import "sse.dart";

void main() {
  // A Wednesday, mid-month, in UTC.
  final now = DateTime.utc(2026, 11, 4, 15, 30);

  group("Rate limits off a reply", () {
    test("a Go duration, as both hosts write the time to a reset", () {
      expect(
        RateLimitClient.durationOf("2m59.56s"),
        const Duration(minutes: 2, seconds: 59, milliseconds: 560),
      );
      expect(RateLimitClient.durationOf("6m0s"), const Duration(minutes: 6));
      expect(
        RateLimitClient.durationOf("120ms"),
        const Duration(milliseconds: 120),
      );
      expect(
        RateLimitClient.durationOf("1h2m"),
        const Duration(hours: 1, minutes: 2),
      );
      expect(RateLimitClient.durationOf("soon"), isNull);
      expect(RateLimitClient.durationOf(""), isNull);
    });

    List<UsageWindow> read(RateLimitClient client, Map<String, String> h) =>
        RateLimitClient.usageOfHeaders(client.rateLimits, h, now);

    final groq = GroqClient(baseUrl: Uri.parse("https://api.groq.com/v1"));
    final openAi = OpenAiPlatformClient(
      baseUrl: Uri.parse("https://api.openai.com/v1"),
    );

    test("Groq's daily requests and tokens per minute", () {
      expect(
        read(groq, {
          "x-ratelimit-limit-requests": "14400",
          "x-ratelimit-remaining-requests": "14370",
          "x-ratelimit-reset-requests": "2m59.56s",
          "x-ratelimit-limit-tokens": "18000",
          "x-ratelimit-remaining-tokens": "17997",
          "x-ratelimit-reset-tokens": "7.66s",
        }),
        [
          UsageWindow(
            label: Phrase((tr) => tr.catalog.dailyRequests),
            used: 30,
            max: 14400,
            unit: UsageUnit.requests,
            resetsAt: now.add(
              const Duration(minutes: 2, seconds: 59, milliseconds: 560),
            ),
          ),
          UsageWindow(
            label: Phrase((tr) => tr.catalog.tokensPerMinute),
            used: 3,
            max: 18000,
            unit: UsageUnit.tokens,
            resetsAt: now.add(const Duration(seconds: 7, milliseconds: 660)),
          ),
        ],
      );
    });

    test("OpenAI's requests, tokens and project tokens per minute", () {
      expect(
        read(openAi, {
          "x-ratelimit-limit-requests": "60",
          "x-ratelimit-remaining-requests": "59",
          "x-ratelimit-reset-requests": "1s",
          "x-ratelimit-limit-tokens": "150000",
          "x-ratelimit-remaining-tokens": "149984",
          "x-ratelimit-reset-tokens": "6m0s",
          "x-ratelimit-limit-project-tokens": "60000",
          "x-ratelimit-remaining-project-tokens": "57000",
          "x-ratelimit-reset-project-tokens": "3s",
        }),
        [
          UsageWindow(
            label: Phrase((tr) => tr.catalog.requestsPerMinute),
            used: 1,
            max: 60,
            unit: UsageUnit.requests,
            resetsAt: now.add(const Duration(seconds: 1)),
          ),
          UsageWindow(
            label: Phrase((tr) => tr.catalog.tokensPerMinute),
            used: 16,
            max: 150000,
            unit: UsageUnit.tokens,
            resetsAt: now.add(const Duration(minutes: 6)),
          ),
          UsageWindow(
            label: Phrase((tr) => tr.catalog.projectTokensPerMinute),
            used: 3000,
            max: 60000,
            unit: UsageUnit.tokens,
            resetsAt: now.add(const Duration(seconds: 3)),
          ),
        ],
      );
    });

    test(
      "a pair that cannot be read, or a pace with no reset, is left out",
      () {
        expect(
          read(openAi, {
            // A pace with nothing to say how old it is.
            "x-ratelimit-limit-requests": "60",
            "x-ratelimit-remaining-requests": "59",
            "x-ratelimit-limit-tokens": "not a number",
            "x-ratelimit-remaining-tokens": "3",
            "x-ratelimit-reset-tokens": "1s",
            "x-ratelimit-limit-project-tokens": "10",
            "x-ratelimit-remaining-project-tokens": "-1",
            "x-ratelimit-reset-project-tokens": "1s",
          }),
          isEmpty,
        );
        // A daily allowance with no reset is still an allowance.
        expect(
          read(groq, {
            "x-ratelimit-limit-requests": "1000",
            "x-ratelimit-remaining-requests": "999",
          }).single.resetsAt,
          isNull,
        );
        expect(read(groq, const {}), isEmpty);
      },
    );

    test("the client keeps its last reply's, each until its reset", () async {
      final client = OpenAiPlatformClient(
        baseUrl: Uri.parse("https://api.openai.com/v1"),
        httpClient: MockClient.streaming(
          (_, _) async => sseResponse(
            const ["[DONE]"],
            headers: {
              "x-ratelimit-limit-requests": "60",
              "x-ratelimit-remaining-requests": "59",
              "x-ratelimit-reset-requests": "1s",
              "x-ratelimit-limit-tokens": "150000",
              "x-ratelimit-remaining-tokens": "149984",
              "x-ratelimit-reset-tokens": "6m0s",
            },
          ),
        ),
      );
      List<String> shownAt(Duration later) => withClock(
        Clock.fixed(now.add(later)),
        () => [for (final window in client.reportedUsage) window.label.english],
      );

      expect(client.reportedUsage, isEmpty);
      await withClock(
        Clock.fixed(now),
        () => client.stream(const [], model: "gpt-test").toList(),
      );
      expect(shownAt(Duration.zero), [
        "Requests per minute",
        "Tokens per minute",
      ]);
      expect(shownAt(const Duration(seconds: 2)), ["Tokens per minute"]);
      expect(shownAt(const Duration(minutes: 7)), isEmpty);
    });
  });

  group("OpenRouter", () {
    Map<String, dynamic> key({num? limit, num? remaining, String? reset}) => {
      "data": {
        "label": "sk-or-v1-abc",
        "limit": limit,
        "limit_remaining": remaining,
        "limit_reset": reset,
        "usage": 40.0,
      },
    };

    test("a capped key is what is spent of its cap, resetting by period", () {
      expect(
        OpenRouterProvider.usageOfKey(
          key(limit: 300, remaining: 212.5, reset: "monthly"),
          now,
        ),
        [
          UsageWindow(
            label: Phrase((tr) => tr.model.monthly),
            used: 87.5,
            max: 300,
            unit: UsageUnit.usd,
            resetsAt: DateTime.utc(2026, 12),
          ),
        ],
      );
    });

    test("a weekly cap resets on the next Monday, a daily one at midnight", () {
      expect(OpenRouterPeriod.weekly.nextAfter(now), DateTime.utc(2026, 11, 9));
      expect(OpenRouterPeriod.daily.nextAfter(now), DateTime.utc(2026, 11, 5));
      // A Monday itself waits a whole week rather than none.
      expect(
        OpenRouterPeriod.weekly.nextAfter(DateTime.utc(2026, 11, 9, 1)),
        DateTime.utc(2026, 11, 16),
      );
    });

    test("a cap that never resets says so, and no cap is nothing to show", () {
      expect(
        OpenRouterProvider.usageOfKey(
          key(limit: 50, remaining: 10),
          now,
        ).single,
        UsageWindow(
          label: Phrase((tr) => tr.catalog.creditLimit),
          used: 40,
          max: 50,
          unit: UsageUnit.usd,
        ),
      );
      expect(OpenRouterProvider.usageOfKey(key(), now), isEmpty);
    });

    test("asks /key with the key", () async {
      final asked = <http.Request>[];
      final usage = await const OpenRouterProvider().usage(
        "sk-test",
        httpClient: MockClient((request) async {
          asked.add(request);
          return http.Response(
            jsonEncode(key(limit: 10, remaining: 4, reset: "daily")),
            200,
          );
        }),
      );
      expect(asked.single.url.toString(), "https://openrouter.ai/api/v1/key");
      expect(asked.single.headers["authorization"], "Bearer sk-test");
      expect((usage.single as UsageWindow).used, 6);
    });

    test("an endpoint that answers otherwise is a failure, not nothing", () {
      expect(
        const OpenRouterProvider().usage(
          "sk-test",
          httpClient: MockClient((_) async => http.Response("nope", 500)),
        ),
        throwsA(isA<LlmException>()),
      );
    });
  });

  group("Ollama Cloud", () {
    test("the plan's credits are an allowance, bought ones a balance", () {
      expect(
        OllamaCloudProvider.usageOf({
          "included": {
            "balance_usd": 72.5,
            "allowance_usd": 100,
            "period": {
              "from": "2026-10-15T09:30:00Z",
              "until": "2026-11-15T09:30:00Z",
            },
          },
          "purchased": {"balance_usd": 25},
        }),
        [
          UsageWindow(
            label: Phrase((tr) => tr.catalog.monthlyCredits),
            used: 27.5,
            max: 100,
            unit: UsageUnit.usd,
            resetsAt: DateTime.utc(2026, 11, 15, 9, 30),
          ),
          CreditBalance(
            label: Phrase((tr) => tr.catalog.purchasedCredits),
            usd: 25,
          ),
        ],
      );
    });

    test("no bought credits is no balance row", () {
      expect(
        OllamaCloudProvider.usageOf({
          "included": {"balance_usd": 60, "allowance_usd": 60},
          "purchased": {"balance_usd": 0},
        }),
        [
          UsageWindow(
            label: Phrase((tr) => tr.catalog.monthlyCredits),
            used: 0,
            max: 60,
            unit: UsageUnit.usd,
          ),
        ],
      );
    });

    test("a plan from before credits gives its session and weekly limits", () {
      expect(
        OllamaCloudProvider.usageOf({
          "included": {
            "session": {
              "remaining_percent": 75,
              "resets_at": "2026-10-01T07:00:00Z",
            },
            "weekly": {
              "remaining_percent": 40,
              "resets_at": "2026-10-05T00:00:00Z",
            },
          },
          "purchased": {"balance_usd": 0},
        }),
        [
          UsageWindow(
            label: Phrase((tr) => tr.catalog.session),
            used: 0.25,
            max: 1,
            unit: UsageUnit.share,
            resetsAt: DateTime.utc(2026, 10, 1, 7),
          ),
          UsageWindow(
            label: Phrase((tr) => tr.model.weekly),
            used: 0.6,
            max: 1,
            unit: UsageUnit.share,
            resetsAt: DateTime.utc(2026, 10, 5),
          ),
        ],
      );
    });

    test("asks ollama.com's /api/balance, not under /v1", () async {
      final asked = <Uri>[];
      await const OllamaCloudProvider().usage(
        "key",
        httpClient: MockClient((request) async {
          asked.add(request.url);
          return http.Response("{}", 200);
        }),
      );
      expect(asked.single.toString(), "https://ollama.com/api/balance");
    });
  });

  group("Mistral", () {
    Map<String, dynamic> budget(Object size, Object percent, String? cur) => {
      "currency": cur,
      "initial_budget": size,
      "usage_percentage": percent,
      "payg_enabled": false,
      "reset_at": "2026-12-01T00:00:00Z",
    };

    test("a dollar budget in dollars, a euro one as a share", () {
      expect(
        MistralProvider.usageOfBudget({
          "api_budget": budget(300, 42.5, "USD"),
          "vibe_budget": budget(20, 10, "EUR"),
        }),
        [
          UsageWindow(
            label: Phrase((tr) => tr.catalog.apiBudget),
            used: 127.5,
            max: 300,
            unit: UsageUnit.usd,
            resetsAt: DateTime.utc(2026, 12),
          ),
          UsageWindow(
            label: Phrase((tr) => tr.catalog.vibeBudget),
            used: 0.1,
            max: 1,
            unit: UsageUnit.share,
            resetsAt: DateTime.utc(2026, 12),
          ),
        ],
      );
    });

    test("numbers written as strings, as the documented examples do", () {
      expect(
        (MistralProvider.usageOfBudget({
                  "api_budget": budget("300", "50", "USD"),
                }).single
                as UsageWindow)
            .used,
        150,
      );
    });

    test("a budget of no size is left out, not shown all spent", () {
      expect(
        MistralProvider.usageOfBudget({
          "api_budget": budget(0, 0, null),
          "vibe_budget": budget(0, 0, null),
        }),
        isEmpty,
      );
    });

    test("asks /v1/billing/budget with the key", () async {
      final asked = <http.Request>[];
      await MistralProvider().usage(
        "key",
        httpClient: MockClient((request) async {
          asked.add(request);
          return http.Response("{}", 200);
        }),
      );
      expect(
        asked.single.url.toString(),
        "https://api.mistral.ai/v1/billing/budget",
      );
      expect(asked.single.headers["authorization"], "Bearer key");
    });
  });

  group("Codex CLI", () {
    test("the plan's windows are shares named by how long they run", () {
      expect(
        CodexCliProvider.usageOfLimits({
          "rateLimits": {
            "primary": {
              "usedPercent": 12.5,
              "windowDurationMins": 300,
              "resetsAt": 1794787200,
            },
            "secondary": {"usedPercent": 40, "windowDurationMins": 10080},
            "credits": {"hasCredits": true, "balance": "12"},
          },
        }),
        [
          UsageWindow(
            label: Phrase((tr) => tr.models.fiveHour),
            used: 0.125,
            max: 1,
            unit: UsageUnit.share,
            resetsAt: DateTime.utc(2026, 11, 16),
          ),
          UsageWindow(
            label: Phrase((tr) => tr.model.weekly),
            used: 0.4,
            max: 1,
            unit: UsageUnit.share,
          ),
        ],
      );
    });

    test("a workspace's dollar cap is a window, an unlimited one nothing", () {
      Map<String, dynamic> capped(String limit, String unit) => {
        "rateLimits": {
          "primary": null,
          "secondary": null,
          "individualLimit": {
            "unit": unit,
            "used": "12.50",
            "limit": limit,
            "remainingPercent": 75,
            "resetsAt": 1794787200,
          },
        },
      };
      expect(CodexCliProvider.usageOfLimits(capped("50", "usd")), [
        UsageWindow(
          label: Phrase((tr) => tr.models.monthlySpend),
          used: 12.5,
          max: 50,
          unit: UsageUnit.usd,
          resetsAt: DateTime.utc(2026, 11, 16),
        ),
      ]);
      expect(
        CodexCliProvider.usageOfLimits(capped("unlimited", "usd")),
        isEmpty,
      );
      expect(CodexCliProvider.usageOfLimits(capped("50", "credit")), isEmpty);
    });

    test("a window's length as the user knows it", () {
      expect(CodexCliProvider.windowLabel(1440).english, "Daily");
      expect(CodexCliProvider.windowLabel(4320).english, "3-day");
      expect(CodexCliProvider.windowLabel(90).english, "90-minute");
      expect(CodexCliProvider.windowLabel(null).english, "Usage limit");
    });
  });

  group("describeUsage", () {
    test("says what is spent of what, and when it starts again", () {
      expect(
        describeUsage(
          UsageWindow(
            label: Phrase((tr) => tr.model.monthly),
            used: 87.5,
            max: 300,
            unit: UsageUnit.usd,
            resetsAt: now.add(const Duration(days: 26, hours: 8)),
          ),
          now,
          AppLanguage.english.translations,
        ),
        r"Monthly: $87.50 of $300.00 · resets in 26 days",
      );
      expect(
        describeUsage(
          UsageWindow(
            label: Phrase((tr) => tr.model.weekly),
            used: 0.123,
            max: 1,
            unit: UsageUnit.share,
          ),
          now,
          AppLanguage.english.translations,
        ),
        "Weekly: 12% used",
      );
      expect(
        describeUsage(
          UsageWindow(
            label: Phrase((tr) => tr.models.tokens),
            used: 1200,
            max: 5000,
            unit: UsageUnit.tokens,
          ),
          now,
          AppLanguage.english.translations,
        ),
        "Tokens: 1200 of 5000 tokens",
      );
      expect(
        describeUsage(
          UsageWindow(
            label: Phrase((tr) => tr.catalog.dailyRequests),
            used: 30,
            max: 14400,
            unit: UsageUnit.requests,
            resetsAt: now.add(const Duration(hours: 1, minutes: 5)),
          ),
          now,
          AppLanguage.english.translations,
        ),
        "Daily requests: 30 of 14400 requests · resets in 1 hour",
      );
      expect(
        describeUsage(
          CreditBalance(
            label: Phrase((tr) => tr.catalog.purchasedCredits),
            usd: 25,
          ),
          now,
          AppLanguage.english.translations,
        ),
        r"Purchased credits: $25.00 left",
      );
    });
  });
}
