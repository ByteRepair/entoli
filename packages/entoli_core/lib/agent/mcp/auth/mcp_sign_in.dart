import "dart:async";
import "dart:convert";
import "dart:math";

import "package:crypto/crypto.dart";
import "package:http/http.dart" as http;

import "../../../model/link_launcher.dart";
import "../protocol/mcp_errors.dart";
import "../transport/http_transport.dart";
import "mcp_tokens.dart";
import "oauth_discovery.dart";

export "../protocol/mcp_errors.dart";
export "mcp_tokens.dart";
export "oauth_discovery.dart";

/// The document that names Entoli to a sign-in server which takes client
/// metadata documents: its URL is the client id. The file is
/// `tool/mcp/oauth-client.json`, served from there.
const mcpClientMetadataUrl =
    "https://mcp.entoli.byterepair.io/oauth/client.json";

/// The loopback ports a sign-in's redirect may come back to: fixed, since the
/// metadata document lists its redirects whole, and three, since one may be
/// taken.
const mcpRedirectPorts = [47821, 47822, 47823];

Uri mcpRedirectUri(int port) => Uri.parse("http://127.0.0.1:$port/callback");

/// A loopback listener a sign-in's redirect comes back to.
abstract interface class McpRedirect {
  Uri get uri;

  /// The URL the browser was sent back to.
  Future<Uri> get callback;

  Future<void> close();
}

/// Opens an [McpRedirect] on the first of [mcpRedirectPorts] that is free.
/// The platform's, being a socket.
abstract interface class McpRedirectCatcher {
  Future<McpRedirect> open();
}

/// A client registered with a sign-in server: the user's own, or one this
/// sign-in registered.
class McpClient {
  const McpClient(this.id, [this.secret]);

  final String id;
  final String? secret;
}

/// Signs the user in to an MCP server with OAuth 2.1: the server's sign-in
/// found, Entoli named to it, the user sent to its page in the browser and
/// the code they come back with exchanged for tokens.
class McpSignIn {
  McpSignIn({
    required this.httpClient,
    required this.launcher,
    required this.catcher,
  });

  final http.Client httpClient;
  final LinkLauncher launcher;
  final McpRedirectCatcher catcher;

  /// How long the user has to finish in the browser.
  static const _wait = Duration(minutes: 10);

  /// Tokens for [server]. [own] is a client the user registered themselves,
  /// which is used in place of any other.
  Future<McpTokens> signIn(
    Uri server, {
    McpChallenge? challenge,
    McpClient? own,
  }) async {
    final found = await discoverSignIn(
      httpClient,
      server,
      challenge: challenge,
    );
    final authorize = found.server.authorizationEndpoint;
    if (!_safe(authorize) || !_safe(found.server.tokenEndpoint)) {
      throw const McpSignInFailed("The server's sign-in is not over HTTPS.");
    }
    final redirect = await catcher.open();
    try {
      final client = own ?? await _register(found.server, redirect.uri);
      final verifier = _random(64);
      final state = _random(32);
      final page = authorize.replace(
        queryParameters: {
          ...authorize.queryParameters,
          "response_type": "code",
          "client_id": client.id,
          "redirect_uri": "${redirect.uri}",
          "code_challenge": _challengeOf(verifier),
          "code_challenge_method": "S256",
          "state": state,
          "resource": "${found.resource}",
          "scope": ?found.scope,
        },
      );
      if (!await launcher.openExternal(page)) {
        throw const McpSignInFailed("No browser would open the sign-in page.");
      }
      final back = (await redirect.callback.timeout(
        _wait,
        onTimeout: () => throw const McpSignInFailed("The sign-in timed out."),
      )).queryParameters;
      if (back["state"] != state) {
        throw const McpSignInFailed(
          "The sign-in came back for another request.",
        );
      }
      if (back["error"] case final error?) {
        throw McpSignInFailed(
          "The sign-in was refused: ${back["error_description"] ?? error}.",
        );
      }
      if ((back["iss"] != null || found.server.returnsIssuer) &&
          back["iss"] != found.server.issuer) {
        throw const McpSignInFailed(
          "The sign-in came back from another server.",
        );
      }
      final code = back["code"];
      if (code == null) {
        throw const McpSignInFailed("The sign-in sent no code.");
      }
      final answer = await _token(found.server.tokenEndpoint, client, {
        "grant_type": "authorization_code",
        "code": code,
        "redirect_uri": "${redirect.uri}",
        "code_verifier": verifier,
        "resource": "${found.resource}",
      });
      return McpTokens(
        accessToken: answer["access_token"] as String,
        refreshToken: answer["refresh_token"] as String?,
        expiresAt: McpTokens.expiryOf(answer),
        scope: answer["scope"] as String? ?? found.scope,
        issuer: found.server.issuer,
        tokenEndpoint: found.server.tokenEndpoint,
        clientId: client.id,
        clientSecret: client.secret,
        resource: found.resource,
      );
    } finally {
      await redirect.close();
    }
  }

  /// [tokens] renewed with their refresh token, from the issuer that gave
  /// them; null where there is none, or the issuer refuses it.
  Future<McpTokens?> refresh(McpTokens tokens) async {
    final refresh = tokens.refreshToken;
    if (refresh == null) return null;
    try {
      final answer = await _token(
        tokens.tokenEndpoint,
        McpClient(tokens.clientId, tokens.clientSecret),
        {
          "grant_type": "refresh_token",
          "refresh_token": refresh,
          "resource": "${tokens.resource}",
        },
      );
      return tokens.renewed(answer);
    } on McpSignInFailed {
      return null;
    }
  }

  /// Entoli as a client of [server]: by its metadata document where the
  /// server takes one, else registered on the spot.
  Future<McpClient> _register(McpAuthServer server, Uri redirect) async {
    if (server.takesMetadataDocuments) {
      return const McpClient(mcpClientMetadataUrl);
    }
    final endpoint = server.registrationEndpoint;
    if (endpoint == null) {
      throw const McpSignInFailed(
        "The server does not let Entoli register. Enter a client id for it "
        "on its page in Settings > MCP.",
      );
    }
    final response = await httpClient.post(
      endpoint,
      headers: {"Content-Type": "application/json"},
      body: jsonEncode({
        "client_name": "Entoli",
        "redirect_uris": ["$redirect"],
        "grant_types": ["authorization_code", "refresh_token"],
        "response_types": ["code"],
        "token_endpoint_auth_method": "none",
        "application_type": "native",
      }),
    );
    final answer = _json(response);
    if (response.statusCode >= 300 || answer["client_id"] is! String) {
      throw const McpSignInFailed("The server would not register Entoli.");
    }
    return McpClient(
      answer["client_id"] as String,
      answer["client_secret"] as String?,
    );
  }

  Future<Map<String, Object?>> _token(
    Uri endpoint,
    McpClient client,
    Map<String, String> form,
  ) async {
    final http.Response response;
    try {
      response = await httpClient.post(
        endpoint,
        headers: {"Accept": "application/json"},
        body: {
          ...form,
          "client_id": client.id,
          "client_secret": ?client.secret,
        },
      );
    } on http.ClientException catch (e) {
      throw McpConnectionError(
        "The sign-in server could not be reached: ${e.message}",
      );
    }
    final answer = _json(response);
    if (response.statusCode != 200 || answer["access_token"] is! String) {
      throw McpSignInFailed(
        "The server would not give a token: "
        "${answer["error_description"] ?? answer["error"] ?? response.statusCode}.",
      );
    }
    return answer;
  }

  static Map<String, Object?> _json(http.Response response) {
    try {
      if (jsonDecode(response.body) case final Map json) return json.cast();
    } on FormatException {
      // Not JSON: an empty answer, read as such below.
    }
    return const {};
  }

  /// HTTPS, or a server on this machine.
  static bool _safe(Uri url) =>
      url.scheme == "https" ||
      (url.scheme == "http" &&
          const {"localhost", "127.0.0.1", "::1"}.contains(url.host));

  static final _rng = Random.secure();
  static const _unreserved =
      "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~";

  static String _random(int length) => String.fromCharCodes([
    for (var i = 0; i < length; i++)
      _unreserved.codeUnitAt(_rng.nextInt(_unreserved.length)),
  ]);

  static String _challengeOf(String verifier) => base64Url
      .encode(sha256.convert(ascii.encode(verifier)).bytes)
      .replaceAll("=", "");
}

/// A server's requests signed with what its sign-in left: renewed before
/// they are spent and when the server refuses them, and the user asked
/// again only where renewing cannot help.
class OAuthMcpCredentials implements McpCredentials {
  OAuthMcpCredentials({
    required this.server,
    required this.vault,
    required this.signIn,
  });

  /// The server's id, which its tokens are kept under.
  final String server;
  final McpTokenVault vault;
  final McpSignIn signIn;

  Future<McpTokens?>? _renewing;

  @override
  Future<String?> authorization() async {
    var tokens = vault.tokensOf(server);
    if (tokens != null && tokens.spent()) tokens = await _renew(tokens);
    return tokens == null ? null : "Bearer ${tokens.accessToken}";
  }

  @override
  Future<bool> recover(McpChallenge challenge) async {
    if (challenge.wantsMoreScope) {
      throw const McpSignInNeeded("it asks for more access than was granted");
    }
    final tokens = vault.tokensOf(server);
    if (tokens == null) throw const McpSignInNeeded();
    if (await _renew(tokens) == null) throw const McpSignInNeeded();
    return true;
  }

  /// One renewal at a time: two requests refused together renew once.
  Future<McpTokens?> _renew(McpTokens tokens) => _renewing ??= () async {
    try {
      final renewed = await signIn.refresh(tokens);
      if (renewed != null) await vault.keep(server, renewed);
      return renewed;
    } finally {
      _renewing = null;
    }
  }();
}
