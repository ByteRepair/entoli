import "dart:async";
import "dart:convert";

import "package:clock/clock.dart";
import "package:flutter_test/flutter_test.dart";
import "package:http/http.dart" as http;
import "package:http/testing.dart";
import "package:entoli_app/data/builtin/llm/providers/presets.dart";
import "package:entoli_app/data/builtin/llm/providers/xai_account.dart";
import "package:entoli_core/agent/llm/llm_client.dart";
import "package:entoli_core/model/app_secrets.dart";
import "package:entoli_core/model/llm_provider.dart";
import "package:entoli_core/model/model_registry.dart";

import "../../../fakes.dart";

/// xAI's servers played by hand: each request recorded, each answered by
/// [answer].
class _Xai {
  _Xai(this.answer);

  final http.Response Function(http.Request request) answer;
  final requests = <http.Request>[];

  late final client = MockClient((request) async {
    requests.add(request);
    return answer(request);
  });

  List<String> get paths => [for (final r in requests) r.url.path];
}

http.Response _json(Object body, [int status = 200]) =>
    http.Response(jsonEncode(body), status);

void main() {
  late AppSecrets secrets;
  const id = "grok-1";

  setUp(() => secrets = AppSecrets(FakeSecretStore()));

  GrokProvider grok(_Xai xai) => GrokProvider.over(
    GrokProvider.preset.copyWith(id: id),
    secrets: secrets,
    httpClient: xai.client,
  );

  Future<void> store(XaiTokens tokens) =>
      secrets.setAccountTokens(id, tokens.encode());

  XaiTokens? stored() => XaiTokens.decode(secrets.accountTokens(id));

  group("the device sign-in", () {
    Future<XaiSignIn> start(_Xai xai) => XaiSignIn.start(
      XaiAccount(id, secrets, xai.client),
      wait: (_) async {},
    );

    http.Response device() => _json({
      "device_code": "dev",
      "user_code": "ABCD-1234",
      "verification_uri": "https://accounts.x.ai/device",
      "verification_uri_complete": "https://accounts.x.ai/device?code=ABCD",
      "interval": 5,
    });

    test(
      "shows the page and its code, and keeps the tokens it ends in",
      () async {
        final polls = [
          _json({"error": "authorization_pending"}, 400),
          _json({"error": "slow_down"}, 400),
          _json({
            "access_token": "a1",
            "refresh_token": "r1",
            "expires_in": 3600,
          }),
        ];
        final xai = _Xai(
          (r) =>
              r.url.path.endsWith("device/code") ? device() : polls.removeAt(0),
        );
        final signIn = await start(xai);

        expect(signIn.page.value?.url.query, "code=ABCD");
        expect(signIn.page.value?.code, "ABCD-1234");
        expect(await signIn.result, isTrue);
        expect(stored()?.access, "a1");
        expect(stored()?.refresh, "r1");
        expect(xai.requests.first.bodyFields["scope"], contains("api:access"));
        expect(
          xai.requests.last.bodyFields["grant_type"],
          "urn:ietf:params:oauth:grant-type:device_code",
        );
      },
    );

    for (final (error, said) in [
      ("expired_token", "expired"),
      ("access_denied", "declined"),
    ]) {
      test("ends on $error, saying why", () async {
        final xai = _Xai(
          (r) => r.url.path.endsWith("device/code")
              ? device()
              : _json({"error": error}, 400),
        );
        final signIn = await start(xai);
        expect(await signIn.result, isFalse);
        expect(signIn.failure?.english, contains(said));
        expect(stored(), isNull);
      });
    }

    test("stops asking once cancelled", () async {
      final xai = _Xai(
        (r) => r.url.path.endsWith("device/code")
            ? device()
            : _json({"error": "authorization_pending"}, 400),
      );
      final signIn = await start(xai);
      await signIn.cancel();
      expect(await signIn.result, isFalse);
    });

    test("cancelled while asked, keeps nothing it was answered", () async {
      late XaiSignIn signIn;
      final xai = _Xai((r) {
        if (r.url.path.endsWith("device/code")) return device();
        unawaited(signIn.cancel());
        return _json({"access_token": "a1", "refresh_token": "r1"});
      });
      signIn = await start(xai);
      expect(await signIn.result, isFalse);
      expect(stored(), isNull);
    });

    test("asks again past a dropped connection or a server error", () async {
      final polls = <http.Response Function()>[
        () => throw http.ClientException("down"),
        () => http.Response("", 503),
        () => _json({"access_token": "a1"}),
      ];
      final xai = _Xai(
        (r) =>
            r.url.path.endsWith("device/code") ? device() : polls.removeAt(0)(),
      );
      final signIn = await start(xai);
      expect(await signIn.result, isTrue);
      expect(stored()?.access, "a1");
    });
  });

  group("a request", () {
    final now = DateTime(2027, 1, 2, 12);

    test(
      "goes to api.x.ai with the token and Entoli's system message only",
      () async {
        final xai = _Xai((_) => http.Response("data: [DONE]\n\n", 200));
        await store(
          XaiTokens(
            access: "a1",
            refresh: "r1",
            expires: now.add(const Duration(hours: 1)),
          ),
        );
        await withClock(Clock.fixed(now), () async {
          await grok(xai).client(null).stream([
            const LlmMessage(role: LlmRole.system, text: "Entoli's prompt"),
            const LlmMessage(role: LlmRole.user, text: "hi"),
          ], model: "grok-4.7").drain<void>();
        });
        final sent = xai.requests.single;
        expect("${sent.url}", "https://api.x.ai/v1/chat/completions");
        expect(sent.headers["authorization"], "Bearer a1");
        final messages = (jsonDecode(sent.body) as Map)["messages"] as List;
        expect(
          [
            for (final m in messages)
              if (m["role"] == "system") m["content"],
          ],
          ["Entoli's prompt"],
        );
      },
    );

    test("renews a token within a minute of its end first", () async {
      final xai = _Xai(
        (r) => r.url.host == "auth.x.ai"
            ? _json({"access_token": "a2", "expires_in": 3600})
            : http.Response("data: [DONE]\n\n", 200),
      );
      await store(
        XaiTokens(
          access: "a1",
          refresh: "r1",
          expires: now.add(const Duration(seconds: 30)),
        ),
      );
      await withClock(Clock.fixed(now), () async {
        await grok(xai).client(null).stream([
          const LlmMessage(role: LlmRole.user, text: "hi"),
        ], model: "grok-4.7").drain<void>();
      });
      expect(xai.paths, ["/oauth2/token", "/v1/chat/completions"]);
      expect(xai.requests.last.headers["authorization"], "Bearer a2");
      // A refresh naming no new refresh token keeps the old one.
      expect(stored()?.refresh, "r1");
    });

    test("refused with a 401, renews once and is sent again", () async {
      var chats = 0;
      final xai = _Xai((r) {
        if (r.url.host == "auth.x.ai") return _json({"access_token": "a2"});
        return ++chats == 1
            ? http.Response("", 401)
            : http.Response("data: [DONE]\n\n", 200);
      });
      await store(const XaiTokens(access: "a1", refresh: "r1"));
      await grok(xai).client(null).stream([
        const LlmMessage(role: LlmRole.user, text: "hi"),
      ], model: "grok-4.7").drain<void>();
      expect(xai.paths, [
        "/v1/chat/completions",
        "/oauth2/token",
        "/v1/chat/completions",
      ]);
      expect(xai.requests.last.headers["authorization"], "Bearer a2");
    });

    test(
      "whose refresh token is refused signs out and says to sign in",
      () async {
        final xai = _Xai((_) => _json({"error": "invalid_grant"}, 400));
        await store(XaiTokens(access: "a1", refresh: "r1", expires: now));
        await withClock(Clock.fixed(now), () async {
          await expectLater(
            grok(xai).client(null).stream([
              const LlmMessage(role: LlmRole.user, text: "hi"),
            ], model: "grok-4.7").drain<void>(),
            throwsA(
              isA<LlmException>().having(
                (e) => e.message,
                "message",
                contains("Sign in again"),
              ),
            ),
          );
        });
        expect(stored(), isNull);
      },
    );

    test("refused with no refresh token, keeps the sign-in", () async {
      final xai = _Xai((_) => http.Response("", 401));
      await store(const XaiTokens(access: "a1"));
      await expectLater(
        grok(xai).client(null).stream([
          const LlmMessage(role: LlmRole.user, text: "hi"),
        ], model: "grok-4.7").drain<void>(),
        throwsA(isA<LlmException>()),
      );
      expect(stored()?.access, "a1");
    });
  });

  test("an xAI endpoint added by hand is not taken for Grok", () {
    const byHand = LlmProviderConfig(
      catalogId: "xai",
      name: "xAI",
      api: LlmApi.openai,
      baseUrl: "https://api.x.ai/v1",
    );
    expect(presetOf(byHand), isNull);
    expect(presetOf(GrokProvider.preset), isA<GrokProvider>());
    final catalog = ModelCatalog.parse(
      jsonEncode({
        "xai": {
          "models": {
            "grok-4.7": {"name": "Grok 4.7"},
          },
        },
      }),
    );
    expect(catalog.entryOf(GrokProvider.preset), contains("grok-4.7"));
  });

  test("signing out revokes the refresh token and forgets both", () async {
    final xai = _Xai((_) => http.Response("", 200));
    await store(const XaiTokens(access: "a1", refresh: "r1"));
    expect(await grok(xai).signedIn(), isTrue);
    await grok(xai).signOut();
    expect(xai.paths, ["/oauth2/revoke"]);
    expect(xai.requests.single.bodyFields["token"], "r1");
    expect(stored(), isNull);
    expect(await grok(xai).signedIn(), isFalse);
  });
}
