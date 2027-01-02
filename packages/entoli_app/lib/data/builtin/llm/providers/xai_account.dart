import "dart:async";
import "dart:convert";

import "package:clock/clock.dart";
import "package:flutter/foundation.dart" show ValueListenable, ValueNotifier;
import "package:http/http.dart" as http;
import "package:entoli_core/agent/llm/llm_client.dart" show LlmException;
import "package:entoli_core/model/app_secrets.dart";
import "package:entoli_core/model/log.dart";

import "account.dart";

/// xAI's OAuth server, as `auth.x.ai/.well-known/openid-configuration` names
/// it. The client is xAI's public one for the Grok CLI, which OpenCode signs in
/// with too; there is no way to register another.
abstract final class XaiAuth {
  static final _root = Uri.parse("https://auth.x.ai/oauth2/");
  static final deviceCode = _root.resolve("device/code");
  static final token = _root.resolve("token");
  static final revoke = _root.resolve("revoke");
  static const clientId = "b1a00492-073a-47ea-816f-4c329264a828";
  static const scope =
      "openid profile email offline_access grok-cli:access api:access";
}

/// What a sign-in left. Kept in [AppSecrets] by provider id, never logged.
class XaiTokens {
  const XaiTokens({required this.access, this.refresh, this.expires});

  /// [answer], a token endpoint's; a refresh naming no new refresh token
  /// keeps [previous]'s.
  factory XaiTokens.from(Map<String, Object?> answer, {XaiTokens? previous}) =>
      XaiTokens(
        access: answer["access_token"] as String,
        refresh: answer["refresh_token"] as String? ?? previous?.refresh,
        expires: switch (answer["expires_in"]) {
          final num seconds => clock.now().add(
            Duration(seconds: seconds.toInt()),
          ),
          _ => null,
        },
      );

  static XaiTokens? decode(String? stored) {
    if (stored == null) return null;
    try {
      final json = jsonDecode(stored) as Map<String, Object?>;
      return XaiTokens(
        access: json["access"] as String,
        refresh: json["refresh"] as String?,
        expires: switch (json["expires"]) {
          final int ms => DateTime.fromMillisecondsSinceEpoch(ms),
          _ => null,
        },
      );
    } catch (e) {
      logFailure("xai", "stored sign-in would not parse", e.runtimeType);
      return null;
    }
  }

  final String access;
  final String? refresh;
  final DateTime? expires;

  /// Spent, or within a minute of it.
  bool get spent =>
      expires != null &&
      clock.now().add(const Duration(minutes: 1)).isAfter(expires!);

  String encode() => jsonEncode({
    "access": access,
    "refresh": ?refresh,
    "expires": ?expires?.millisecondsSinceEpoch,
  });
}

/// One provider entry's xAI account: its tokens, renewed before they are
/// spent and once when a request is refused.
class XaiAccount {
  XaiAccount(this.providerId, this._secrets, this._http);

  final String providerId;
  final AppSecrets _secrets;
  final http.Client _http;

  /// By provider id: two requests refused together renew once, whichever
  /// client they came through.
  static final _renewing = <String, Future<XaiTokens?>>{};

  XaiTokens? get tokens => XaiTokens.decode(_secrets.accountTokens(providerId));

  Future<void> keep(XaiTokens? tokens) =>
      _secrets.setAccountTokens(providerId, tokens?.encode());

  /// The access token to send, renewed where spent; null where signed out.
  /// Throws where the refresh token was refused, the tokens cleared.
  Future<String?> accessToken() async {
    var tokens = this.tokens;
    if (tokens != null && tokens.spent) tokens = await renew();
    return tokens?.access;
  }

  /// The tokens renewed with the refresh token.
  Future<XaiTokens?> renew() => _renewing[providerId] ??= _renew().whenComplete(
    // A block: returning the removed future would wait on itself.
    () {
      _renewing.remove(providerId);
    },
  );

  Future<XaiTokens?> _renew() async {
    final tokens = this.tokens;
    final refresh = tokens?.refresh;
    if (refresh == null) return null;
    final response = await _http.post(
      XaiAuth.token,
      headers: {"accept": "application/json"},
      body: {
        "grant_type": "refresh_token",
        "refresh_token": refresh,
        "client_id": XaiAuth.clientId,
      },
    );
    final answer = _json(response.body);
    if (response.statusCode == 200 && answer["access_token"] is String) {
      final renewed = XaiTokens.from(answer, previous: tokens);
      await keep(renewed);
      return renewed;
    }
    if (answer["error"] == "invalid_grant") {
      await keep(null);
      throw const LlmException(
        "The Grok sign-in has ended. Sign in to Grok again on its provider "
        "page.",
        statusCode: 401,
      );
    }
    throw LlmException(
      "xAI would not renew the sign-in: "
      "${answer["error_description"] ?? answer["error"] ?? response.statusCode}",
      statusCode: response.statusCode,
      retryable: response.statusCode >= 500,
    );
  }

  /// Revokes the refresh token, as far as xAI answers, and forgets both.
  Future<void> signOut() async {
    final token = tokens?.refresh ?? tokens?.access;
    if (token != null) {
      try {
        final response = await _http.post(
          XaiAuth.revoke,
          body: {"token": token, "client_id": XaiAuth.clientId},
        );
        if (response.statusCode != 200) {
          logFailure("xai", "revoking $providerId: ${response.statusCode}");
        }
      } catch (e) {
        logFailure("xai", "revoking $providerId", e);
      }
    }
    await keep(null);
  }

  /// A client whose requests carry this account's token, renewed and sent
  /// once more where xAI refuses one with a 401.
  http.Client client() => _SignedClient(this, _http);
}

Map<String, Object?> _json(String body) {
  try {
    return switch (jsonDecode(body)) {
      final Map<String, Object?> map => map,
      _ => const {},
    };
  } on FormatException {
    return const {};
  }
}

class _SignedClient extends http.BaseClient {
  _SignedClient(this._account, this._inner);

  final XaiAccount _account;
  final http.Client _inner;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final token = await _account.accessToken();
    if (token == null) {
      throw const LlmException(
        "Not signed in to Grok. Sign in on its provider page.",
        statusCode: 401,
      );
    }
    final response = await _inner.send(_signed(request, token));
    // Only a body held whole can be sent again.
    if (response.statusCode != 401 || request is! http.Request) return response;
    await response.stream.drain<void>();
    final renewed = await _account.renew();
    if (renewed == null) {
      await _account.keep(null);
      throw const LlmException(
        "xAI refused the Grok sign-in. Sign in to Grok again on its provider "
        "page.",
        statusCode: 401,
      );
    }
    return _inner.send(_signed(_copy(request), renewed.access));
  }

  static http.BaseRequest _signed(http.BaseRequest request, String token) =>
      request..headers["authorization"] = "Bearer $token";

  static http.Request _copy(http.Request request) =>
      http.Request(request.method, request.url)
        ..headers.addAll(request.headers)
        ..bodyBytes = request.bodyBytes
        ..followRedirects = request.followRedirects
        ..persistentConnection = request.persistentConnection;

  @override
  void close() => _inner.close();
}

/// A device sign-in (RFC 8628): the page to sign in on and the code it shows,
/// then the token endpoint asked at the interval it gives until the user has
/// finished there.
class XaiSignIn implements AccountSignIn {
  XaiSignIn._(this._account, this._http, this._wait);

  /// Asks xAI for a code; throws where it will not give one.
  static Future<XaiSignIn> start(
    XaiAccount account,
    http.Client httpClient, {
    Future<void> Function(Duration) wait = Future.delayed,
  }) async {
    final response = await httpClient.post(
      XaiAuth.deviceCode,
      headers: {"accept": "application/json"},
      body: {"client_id": XaiAuth.clientId, "scope": XaiAuth.scope},
    );
    final answer = _json(response.body);
    final device = answer["device_code"];
    final code = answer["user_code"];
    final url =
        answer["verification_uri_complete"] ?? answer["verification_uri"];
    if (response.statusCode != 200 ||
        device is! String ||
        code is! String ||
        url is! String) {
      throw LlmException(
        "xAI would not start a sign-in: "
        "${answer["error_description"] ?? answer["error"] ?? response.statusCode}",
        statusCode: response.statusCode,
      );
    }
    final signIn = XaiSignIn._(account, httpClient, wait)
      .._page.value = (url: Uri.parse(url), asked: false, code: code);
    unawaited(
      signIn._poll(
        device,
        Duration(seconds: (answer["interval"] as num?)?.toInt() ?? 5),
      ),
    );
    return signIn;
  }

  final XaiAccount _account;
  final http.Client _http;
  final Future<void> Function(Duration) _wait;
  final _page = ValueNotifier<SignInPage?>(null);
  final _done = Completer<bool>();
  var _cancelled = false;

  @override
  ValueListenable<SignInPage?> get page => _page;

  @override
  Future<bool> get pageDone => _done.future;

  @override
  Future<bool> get result => _done.future;

  @override
  String? failure;

  /// A device sign-in takes nothing back.
  @override
  void answer(String code) {}

  @override
  Future<void> cancel() async {
    _cancelled = true;
    _end(false);
  }

  void _end(bool ok, [String? why]) {
    if (_done.isCompleted) return;
    failure = why;
    _done.complete(ok);
  }

  Future<void> _poll(String device, Duration interval) async {
    try {
      while (!_cancelled) {
        await _wait(interval);
        if (_cancelled) return;
        final response = await _http.post(
          XaiAuth.token,
          headers: {"accept": "application/json"},
          body: {
            "grant_type": "urn:ietf:params:oauth:grant-type:device_code",
            "device_code": device,
            "client_id": XaiAuth.clientId,
          },
        );
        final answer = _json(response.body);
        if (response.statusCode == 200 && answer["access_token"] is String) {
          await _account.keep(XaiTokens.from(answer));
          return _end(true);
        }
        switch (answer["error"]) {
          case "authorization_pending":
            continue;
          case "slow_down":
            interval += const Duration(seconds: 5);
          case "expired_token":
            return _end(false, "The sign-in code expired. Try again.");
          case "access_denied":
            return _end(false, "The sign-in was declined.");
          case final error:
            logFailure(
              "xai",
              "device sign-in: ${error ?? response.statusCode}",
            );
            return _end(
              false,
              "xAI refused the sign-in: "
              "${answer["error_description"] ?? error ?? response.statusCode}",
            );
        }
      }
    } catch (e) {
      logFailure("xai", "device sign-in", e);
      _end(false, "$e");
    }
  }
}
