import "dart:async";
import "dart:convert";

import "package:clock/clock.dart";
import "package:flutter/foundation.dart" show ValueListenable, ValueNotifier;
import "package:http/http.dart" as http;
import "package:entoli_core/agent/llm/llm_client.dart" show LlmException;
import "package:entoli_core/model/app_secrets.dart";
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/tool_arg.dart";

import "../../../../core/l10n/translation.dart";
import "../../../tls.dart" show replayable;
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

  /// By store and provider id: two requests refused together renew once,
  /// whichever client they came through.
  static final _renewing = <(AppSecrets, String), Future<XaiTokens?>>{};

  String? get _stored => _secrets.accountTokens(providerId);

  XaiTokens? get tokens => XaiTokens.decode(_stored);

  Future<void> keep(XaiTokens? tokens) =>
      _secrets.setAccountTokens(providerId, tokens?.encode());

  /// The access token to send, renewed where spent; null where signed out.
  /// Throws where the refresh token was refused, the tokens cleared.
  Future<String?> accessToken() async {
    var tokens = this.tokens;
    if (tokens != null && tokens.spent) tokens = await renew();
    return tokens?.access;
  }

  /// The tokens renewed with the refresh token; null where there is none.
  Future<XaiTokens?> renew() {
    final key = (_secrets, providerId);
    return _renewing[key] ??= _renew().whenComplete(
      // A block: returning the removed future would wait on itself.
      () {
        _renewing.remove(key);
      },
    );
  }

  Future<XaiTokens?> _renew() async {
    final stored = _stored;
    final tokens = XaiTokens.decode(stored);
    final refresh = tokens?.refresh;
    if (refresh == null) return null;
    final http.Response response;
    try {
      response = await _http.post(
        XaiAuth.token,
        headers: {"accept": "application/json"},
        body: {
          "grant_type": "refresh_token",
          "refresh_token": refresh,
          "client_id": XaiAuth.clientId,
        },
      );
    } on http.ClientException catch (e) {
      throw LlmException(
        "Could not reach ${XaiAuth.token}: $e",
        retryable: true,
      );
    }
    // Signed out, or in again, while it was asked: that answer stands.
    if (_stored != stored) return this.tokens;
    final answer = decodeArgs(response.body) ?? const {};
    if (response.statusCode == 200 && answer["access_token"] is String) {
      final renewed = XaiTokens.from(answer, previous: tokens);
      await keep(renewed);
      return renewed;
    }
    if (answer["error"] == "invalid_grant") {
      await keep(null);
      throw const LlmException(
        "The sign-in has ended. Sign in again on its provider page.",
        statusCode: 401,
      );
    }
    throw LlmException(
      "The sign-in would not renew: ${_oauthError(answer, response)}",
      statusCode: response.statusCode,
      retryable: response.statusCode >= 500,
    );
  }

  /// Revokes the refresh token, as far as xAI answers, and forgets both.
  Future<void> signOut() async {
    final tokens = this.tokens;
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

/// An OAuth error answer's reason (RFC 6749 §5.2), or the status where it
/// gave none.
String _oauthError(Map<String, dynamic> answer, http.Response response) =>
    "${answer["error_description"] ?? answer["error"] ?? response.statusCode}";

class _SignedClient extends http.BaseClient {
  _SignedClient(this._account, this._inner);

  final XaiAccount _account;
  final http.Client _inner;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final token = await _account.accessToken();
    if (token == null) {
      throw const LlmException(
        "Not signed in. Sign in on its provider page.",
        statusCode: 401,
      );
    }
    final response = await _inner.send(_signed(request, token));
    // Only a body held whole can be sent again.
    if (response.statusCode != 401 || request is! http.Request) return response;
    await response.stream.drain<void>();
    // Another request may have renewed it since this one was signed.
    final current = _account.tokens;
    final renewed = current != null && current.access != token
        ? current
        : await _account.renew();
    if (renewed == null) {
      // No refresh token to try: the stored one is kept, a 401 alone not
      // proof the sign-in is gone.
      throw const LlmException(
        "The sign-in was refused. Sign in again on its provider page.",
        statusCode: 401,
      );
    }
    return _inner.send(_signed(replayable(request), renewed.access));
  }

  static http.BaseRequest _signed(http.BaseRequest request, String token) =>
      request..headers["authorization"] = "Bearer $token";

  /// The inner client is shared by every account, so it stays open.
  @override
  void close() {}
}

/// A device sign-in (RFC 8628): the page to sign in on and the code it shows,
/// then the token endpoint asked at the interval it gives until the user has
/// finished there.
class XaiSignIn implements AccountSignIn {
  XaiSignIn._(this._account, this._wait);

  /// Asks xAI for a code; throws where it will not give one.
  static Future<XaiSignIn> start(
    XaiAccount account, {
    Future<void> Function(Duration) wait = Future.delayed,
  }) async {
    final response = await account._http.post(
      XaiAuth.deviceCode,
      headers: {"accept": "application/json"},
      body: {"client_id": XaiAuth.clientId, "scope": XaiAuth.scope},
    );
    final answer = decodeArgs(response.body) ?? const {};
    final device = answer["device_code"];
    final code = answer["user_code"];
    final url =
        answer["verification_uri_complete"] ?? answer["verification_uri"];
    if (response.statusCode != 200 ||
        device is! String ||
        code is! String ||
        url is! String) {
      throw LlmException(
        "xAI would not start a sign-in: ${_oauthError(answer, response)}",
        statusCode: response.statusCode,
      );
    }
    final interval = switch (answer["interval"]) {
      final num seconds => seconds.toInt(),
      _ => 5,
    };
    final signIn = XaiSignIn._(account, wait)
      .._page.value = (url: Uri.parse(url), asked: false, code: code);
    unawaited(signIn._poll(device, Duration(seconds: interval)));
    return signIn;
  }

  final XaiAccount _account;
  final Future<void> Function(Duration) _wait;
  final _page = ValueNotifier<SignInPage?>(null);
  final _done = Completer<bool>();

  bool get _over => _done.isCompleted;

  @override
  ValueListenable<SignInPage?> get page => _page;

  @override
  Future<bool> get pageDone => _done.future;

  @override
  Future<bool> get result => _done.future;

  @override
  Phrase? failure;

  /// A device sign-in takes nothing back.
  @override
  void answer(String code) {}

  @override
  Future<void> cancel() async => _end(false);

  void _end(bool ok, [Phrase? why]) {
    if (_over) return;
    failure = why;
    _done.complete(ok);
  }

  Future<void> _poll(String device, Duration interval) async {
    try {
      while (!_over) {
        await _wait(interval);
        if (_over) return;
        final http.Response response;
        try {
          response = await _account._http.post(
            XaiAuth.token,
            headers: {"accept": "application/json"},
            body: {
              "grant_type": "urn:ietf:params:oauth:grant-type:device_code",
              "device_code": device,
              "client_id": XaiAuth.clientId,
            },
          );
        } on http.ClientException catch (e) {
          // The user may still be on the page: asked again at the next turn.
          logFailure("xai", "device sign-in unreachable", e);
          continue;
        }
        // Cancelled while asked: what it answered is not kept.
        if (_over) return;
        final answer = decodeArgs(response.body) ?? const {};
        if (response.statusCode == 200 && answer["access_token"] is String) {
          await _account.keep(XaiTokens.from(answer));
          return _end(true);
        }
        switch (answer["error"]) {
          case "authorization_pending":
            continue;
          case "slow_down":
            interval += const Duration(seconds: 5);
          case null
              when response.statusCode == 429 || response.statusCode >= 500:
            logFailure("xai", "device sign-in: ${response.statusCode}");
          case "expired_token":
            return _end(false, Phrase((tr) => tr.models.theSignInCodeExpired));
          case "access_denied":
            return _end(false, Phrase((tr) => tr.models.theSignInWasDeclined));
          case final error:
            logFailure(
              "xai",
              "device sign-in: ${error ?? response.statusCode}",
            );
            return _end(
              false,
              Verbatim(
                "xAI refused the sign-in: ${_oauthError(answer, response)}",
              ),
            );
        }
      }
    } catch (e) {
      logFailure("xai", "device sign-in", e);
      _end(false, Verbatim("$e"));
    }
  }
}
