import "dart:async";
import "dart:convert";
import "dart:io";

import "package:crypto/crypto.dart";
import "package:entoli_core/agent/mcp/auth/mcp_sign_in.dart";
import "package:entoli_core/agent/mcp/transport/http_transport.dart";
import "package:entoli_core/model/link_launcher.dart";
import "package:flutter_test/flutter_test.dart";
import "package:http/http.dart" as http;
import "package:http/testing.dart";

import "../../../repo.dart";

final _server = Uri.parse("https://mcp.example/mcp");
const _issuer = "https://auth.example";

/// A sign-in server and the MCP server it protects, over a `MockClient`.
class _Auth {
  _Auth({this.metadataDocuments = true, this.methods = const ["S256"]});

  final bool metadataDocuments;
  final List<String> methods;
  final posts = <http.Request>[];
  var refreshAnswer = <String, Object?>{
    "access_token": "renewed",
    "expires_in": 3600,
  };

  late final client = MockClient((request) async {
    final path = request.url.path;
    Map<String, Object?>? json = switch (path) {
      "/.well-known/oauth-protected-resource/mcp" => {
        "resource": "https://mcp.example/mcp",
        "authorization_servers": [_issuer],
        "scopes_supported": ["read", "write"],
      },
      "/.well-known/oauth-authorization-server" => {
        "issuer": _issuer,
        "authorization_endpoint": "$_issuer/authorize",
        "token_endpoint": "$_issuer/token",
        "registration_endpoint": "$_issuer/register",
        "code_challenge_methods_supported": methods,
        "client_id_metadata_document_supported": metadataDocuments,
        "authorization_response_iss_parameter_supported": true,
      },
      _ => null,
    };
    if (request.method == "POST") {
      posts.add(request);
      json = switch (path) {
        "/register" => {"client_id": "registered-1"},
        "/token" when request.bodyFields["grant_type"] == "refresh_token" =>
          refreshAnswer,
        "/token" => {
          "access_token": "a1",
          "refresh_token": "r1",
          "expires_in": 3600,
        },
        _ => null,
      };
    }
    return json == null
        ? http.Response("", 404)
        : http.Response(jsonEncode(json), 200);
  });

  http.Request get tokenRequest =>
      posts.lastWhere((r) => r.url.path == "/token");
}

/// The user in the browser: approves whatever page they are sent to,
/// coming back with what [back] adds or replaces.
class _Browser implements LinkLauncher, McpRedirectCatcher {
  _Browser([this.back = const {}]);

  final Map<String, String> back;
  final _callback = Completer<Uri>();
  Uri? opened;
  var closed = false;

  @override
  Future<McpRedirect> open() async => _Redirect(this);

  @override
  Future<bool> openExternal(Uri url) async {
    opened = url;
    _callback.complete(
      mcpRedirectUri(mcpRedirectPorts.first).replace(
        queryParameters: {
          "code": "c1",
          "state": url.queryParameters["state"]!,
          "iss": _issuer,
          ...back,
        },
      ),
    );
    return true;
  }

  @override
  Future<bool> openInAppBrowser(Uri url, {required String title}) =>
      openExternal(url);
}

class _Redirect implements McpRedirect {
  _Redirect(this._browser);

  final _Browser _browser;

  @override
  Uri get uri => mcpRedirectUri(mcpRedirectPorts.first);

  @override
  Future<Uri> get callback => _browser._callback.future;

  @override
  Future<void> close() async => _browser.closed = true;
}

class _Vault implements McpTokenVault {
  final kept = <String, McpTokens?>{};

  @override
  McpTokens? tokensOf(String server) => kept[server];

  @override
  Future<void> keep(String server, McpTokens? tokens) async =>
      kept[server] = tokens;
}

McpSignIn _signIn(_Auth auth, _Browser browser) =>
    McpSignIn(httpClient: auth.client, launcher: browser, catcher: browser);

McpTokens _tokens({DateTime? expiresAt, String? refresh = "r1"}) => McpTokens(
  accessToken: "old",
  refreshToken: refresh,
  expiresAt: expiresAt,
  issuer: _issuer,
  tokenEndpoint: Uri.parse("$_issuer/token"),
  clientId: mcpClientMetadataUrl,
  resource: _server,
);

void main() {
  test(
    "a server taking metadata documents is signed in to as Entoli's URL, with PKCE and the resource",
    () async {
      final auth = _Auth();
      final browser = _Browser();
      final tokens = await _signIn(auth, browser).signIn(_server);
      final page = browser.opened!.queryParameters;
      expect(page["client_id"], mcpClientMetadataUrl);
      expect(page["code_challenge_method"], "S256");
      expect(page["resource"], "https://mcp.example/mcp");
      expect(page["scope"], "read write");
      final exchange = auth.tokenRequest.bodyFields;
      final verifier = exchange["code_verifier"]!;
      expect(
        base64Url
            .encode(sha256.convert(ascii.encode(verifier)).bytes)
            .replaceAll("=", ""),
        page["code_challenge"],
      );
      expect(exchange["resource"], "https://mcp.example/mcp");
      expect(tokens.accessToken, "a1");
      expect(tokens.issuer, _issuer);
      expect(browser.closed, isTrue);
      expect(auth.posts.where((r) => r.url.path == "/register"), isEmpty);
    },
  );

  test(
    "a server that does not take them has Entoli register as a native app",
    () async {
      final auth = _Auth(metadataDocuments: false);
      final tokens = await _signIn(auth, _Browser()).signIn(_server);
      final registration =
          jsonDecode(auth.posts.first.body) as Map<String, Object?>;
      expect(registration["application_type"], "native");
      expect(registration["client_name"], "Entoli");
      expect(tokens.clientId, "registered-1");
    },
  );

  test("the user's own client id is used in place of registering", () async {
    final auth = _Auth(metadataDocuments: false);
    final browser = _Browser();
    await _signIn(auth, browser).signIn(_server, own: const McpClient("mine"));
    expect(browser.opened!.queryParameters["client_id"], "mine");
    expect(auth.posts.where((r) => r.url.path == "/register"), isEmpty);
  });

  test(
    "a sign-in server without S256 is refused before the browser opens",
    () async {
      final browser = _Browser();
      await expectLater(
        _signIn(_Auth(methods: ["plain"]), browser).signIn(_server),
        throwsA(isA<McpSignInFailed>()),
      );
      expect(browser.opened, isNull);
    },
  );

  test(
    "a redirect for another request, or from another issuer, is refused",
    () async {
      for (final back in [
        {"state": "forged"},
        {"iss": "https://evil.example"},
      ]) {
        await expectLater(
          _signIn(_Auth(), _Browser(back)).signIn(_server),
          throwsA(isA<McpSignInFailed>()),
          reason: "$back",
        );
      }
    },
  );

  test(
    "a spent token is renewed before the request, keeping the refresh token",
    () async {
      final auth = _Auth();
      final vault = _Vault()
        ..kept["s"] = _tokens(
          expiresAt: DateTime.now().subtract(const Duration(minutes: 5)),
        );
      final credentials = OAuthMcpCredentials(
        server: "s",
        vault: vault,
        signIn: _signIn(auth, _Browser()),
      );
      expect(await credentials.authorization(), "Bearer renewed");
      expect(vault.kept["s"]!.refreshToken, "r1");
      expect(
        auth.tokenRequest.bodyFields["resource"],
        "https://mcp.example/mcp",
      );
    },
  );

  test(
    "a refusal renewing cannot help asks the user to sign in again",
    () async {
      final auth = _Auth()..refreshAnswer = {"error": "invalid_grant"};
      final vault = _Vault()..kept["s"] = _tokens();
      final credentials = OAuthMcpCredentials(
        server: "s",
        vault: vault,
        signIn: _signIn(auth, _Browser()),
      );
      await expectLater(
        credentials.recover(const McpChallenge(status: 401)),
        throwsA(isA<McpSignInNeeded>()),
      );
      await expectLater(
        credentials.recover(
          const McpChallenge(status: 403, error: "insufficient_scope"),
        ),
        throwsA(isA<McpSignInNeeded>()),
      );
    },
  );

  test("the hosted client document names the client id and every redirect", () {
    final document =
        jsonDecode(
              File(repoPath("tool/mcp/oauth-client.json")).readAsStringSync(),
            )
            as Map<String, Object?>;
    expect(document["client_id"], mcpClientMetadataUrl);
    expect(document["redirect_uris"], [
      for (final port in mcpRedirectPorts) "${mcpRedirectUri(port)}",
    ]);
  });
}
