import "dart:convert";

import "package:http/http.dart" as http;

import "../protocol/mcp_errors.dart";
import "../transport/http_transport.dart";

/// What an authorization server says of itself (RFC 8414), as far as a
/// sign-in reads it.
class McpAuthServer {
  const McpAuthServer({
    required this.issuer,
    required this.authorizationEndpoint,
    required this.tokenEndpoint,
    this.registrationEndpoint,
    this.takesMetadataDocuments = false,
    this.returnsIssuer = false,
  });

  /// The metadata in [json], or an [McpSignInFailed] where it cannot be
  /// signed in with: PKCE's S256 is required, and a server that does not
  /// list its methods may not do it.
  factory McpAuthServer.fromJson(Map<String, Object?> json) {
    final methods = json["code_challenge_methods_supported"];
    if (methods is! List || !methods.contains("S256")) {
      throw const McpSignInFailed(
        "The server's sign-in does not support PKCE, which Entoli requires.",
      );
    }
    Uri? endpoint(String key) =>
        json[key] is String ? Uri.tryParse(json[key] as String) : null;
    final authorize = endpoint("authorization_endpoint");
    final token = endpoint("token_endpoint");
    final issuer = json["issuer"];
    if (authorize == null || token == null || issuer is! String) {
      throw const McpSignInFailed(
        "The server's sign-in metadata is incomplete.",
      );
    }
    return McpAuthServer(
      issuer: issuer,
      authorizationEndpoint: authorize,
      tokenEndpoint: token,
      registrationEndpoint: endpoint("registration_endpoint"),
      takesMetadataDocuments:
          json["client_id_metadata_document_supported"] == true,
      returnsIssuer:
          json["authorization_response_iss_parameter_supported"] == true,
    );
  }

  final String issuer;
  final Uri authorizationEndpoint;
  final Uri tokenEndpoint;
  final Uri? registrationEndpoint;

  /// Whether a client may name itself by the URL of a document describing
  /// it, rather than registering.
  final bool takesMetadataDocuments;

  /// Whether the redirect carries `iss`, which is then checked.
  final bool returnsIssuer;
}

/// Where a server's sign-in is, and what it protects.
class McpAuthDiscovery {
  const McpAuthDiscovery({
    required this.resource,
    required this.server,
    this.scope,
  });

  /// The server's canonical URI: what a token is asked for, as `resource`.
  final Uri resource;
  final McpAuthServer server;

  /// What to ask for: the challenge's, else every scope the server lists.
  final String? scope;
}

/// Finds [server]'s sign-in: its protected-resource metadata (RFC 9728),
/// where [challenge] points or at the well-known paths, then the
/// authorization server that names.
Future<McpAuthDiscovery> discoverSignIn(
  http.Client client,
  Uri server, {
  McpChallenge? challenge,
}) async {
  final resource = canonicalResource(server);
  final metadata = await _firstJson(client, [
    if (challenge?.resourceMetadata case final String url) Uri.parse(url),
    ..._wellKnown(server, "oauth-protected-resource"),
  ]);
  if (metadata == null) {
    throw const McpSignInFailed("The server does not say where to sign in.");
  }
  final named = metadata["resource"];
  if (named is String &&
      !_covers(canonicalResource(Uri.parse(named)), resource)) {
    throw const McpSignInFailed(
      "The server's sign-in metadata is for a different server.",
    );
  }
  final servers = metadata["authorization_servers"];
  if (servers is! List || servers.isEmpty || servers.first is! String) {
    throw const McpSignInFailed("The server names no sign-in server.");
  }
  final issuer = Uri.parse(servers.first as String);
  final serverMetadata = await _firstJson(client, [
    ..._wellKnown(issuer, "oauth-authorization-server"),
    ..._wellKnown(issuer, "openid-configuration"),
    if (issuer.path.isNotEmpty && issuer.path != "/")
      issuer.replace(
        path: "${_trimmed(issuer.path)}/.well-known/openid-configuration",
      ),
  ]);
  if (serverMetadata == null) {
    throw const McpSignInFailed("The sign-in server does not describe itself.");
  }
  final scopes = metadata["scopes_supported"];
  return McpAuthDiscovery(
    resource: resource,
    server: McpAuthServer.fromJson(serverMetadata),
    scope:
        challenge?.scope ??
        (scopes is List && scopes.isNotEmpty ? scopes.join(" ") : null),
  );
}

/// [server] as a token's audience: lowercase scheme and host, no fragment,
/// no trailing slash.
Uri canonicalResource(Uri server) => Uri(
  scheme: server.scheme.toLowerCase(),
  host: server.host.toLowerCase(),
  port: server.hasPort ? server.port : null,
  path: _trimmed(server.path),
  query: server.hasQuery ? server.query : null,
);

bool _covers(Uri named, Uri resource) =>
    named.origin == resource.origin &&
    (resource.path == named.path ||
        resource.path.startsWith("${_trimmed(named.path)}/"));

String _trimmed(String path) =>
    path.endsWith("/") ? path.substring(0, path.length - 1) : path;

/// The well-known URLs of [name] for [base]: with its path, then without.
List<Uri> _wellKnown(Uri base, String name) {
  final path = _trimmed(base.path);
  return [
    if (path.isNotEmpty)
      base.replace(path: "/.well-known/$name$path", query: null),
    base.replace(path: "/.well-known/$name", query: null),
  ];
}

Future<Map<String, Object?>?> _firstJson(
  http.Client client,
  List<Uri> urls,
) async {
  for (final url in urls) {
    try {
      final response = await client.get(
        url,
        headers: {"Accept": "application/json"},
      );
      if (response.statusCode != 200) continue;
      if (jsonDecode(response.body) case final Map json) return json.cast();
    } on FormatException {
      continue;
    } on http.ClientException {
      continue;
    }
  }
  return null;
}
