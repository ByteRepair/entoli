import "dart:convert";

import "../../../model/app_secrets.dart";
import "../../../model/mcp_server_config.dart" show mcpSignInKey;

/// What a sign-in left for one server: its tokens, and the client and
/// issuer they were issued to, which every renewal goes back to and nowhere
/// else.
class McpTokens {
  const McpTokens({
    required this.accessToken,
    required this.issuer,
    required this.tokenEndpoint,
    required this.clientId,
    required this.resource,
    this.refreshToken,
    this.expiresAt,
    this.scope,
    this.clientSecret,
  });

  factory McpTokens.fromJson(Map<String, Object?> json) => McpTokens(
    accessToken: json["access"] as String,
    refreshToken: json["refresh"] as String?,
    expiresAt: json["expires"] is int
        ? DateTime.fromMillisecondsSinceEpoch(json["expires"] as int)
        : null,
    scope: json["scope"] as String?,
    issuer: json["issuer"] as String,
    tokenEndpoint: Uri.parse(json["tokenEndpoint"] as String),
    clientId: json["clientId"] as String,
    clientSecret: json["clientSecret"] as String?,
    resource: Uri.parse(json["resource"] as String),
  );

  /// A token endpoint's answer over these: a refresh that
  /// names no new refresh token keeps the old one.
  McpTokens renewed(Map<String, Object?> answer, {DateTime? now}) => McpTokens(
    accessToken: answer["access_token"] as String,
    refreshToken: answer["refresh_token"] as String? ?? refreshToken,
    expiresAt: expiryOf(answer, now: now),
    scope: answer["scope"] as String? ?? scope,
    issuer: issuer,
    tokenEndpoint: tokenEndpoint,
    clientId: clientId,
    clientSecret: clientSecret,
    resource: resource,
  );

  static DateTime? expiryOf(Map<String, Object?> answer, {DateTime? now}) =>
      switch (answer["expires_in"]) {
        final num seconds => (now ?? DateTime.now()).add(
          Duration(seconds: seconds.toInt()),
        ),
        _ => null,
      };

  final String accessToken;
  final String? refreshToken;
  final DateTime? expiresAt;
  final String? scope;
  final String issuer;
  final Uri tokenEndpoint;
  final String clientId;
  final String? clientSecret;
  final Uri resource;

  /// Whether the access token is spent, or will be within a minute.
  bool spent({DateTime? now}) =>
      expiresAt != null &&
      (now ?? DateTime.now())
          .add(const Duration(minutes: 1))
          .isAfter(expiresAt!);

  Map<String, Object?> toJson() => {
    "access": accessToken,
    "refresh": ?refreshToken,
    "expires": ?expiresAt?.millisecondsSinceEpoch,
    "scope": ?scope,
    "issuer": issuer,
    "tokenEndpoint": "$tokenEndpoint",
    "clientId": clientId,
    "clientSecret": ?clientSecret,
    "resource": "$resource",
  };

  String encode() => jsonEncode(toJson());

  static McpTokens? decode(String? stored) {
    if (stored == null) return null;
    try {
      return McpTokens.fromJson((jsonDecode(stored) as Map).cast());
    } on Object {
      return null;
    }
  }
}

/// Where a server's tokens are kept: the secret store, under the server.
abstract interface class McpTokenVault {
  McpTokens? tokensOf(String server);

  /// Stores [tokens], or forgets them where null.
  Future<void> keep(String server, McpTokens? tokens);
}

/// The vault in the app's secret store: each server's tokens under
/// `<server>.oauth`.
class SecretMcpTokenVault implements McpTokenVault {
  const SecretMcpTokenVault(this._secrets);

  final AppSecrets _secrets;

  static String keyOf(String server) => mcpSignInKey(server);

  @override
  McpTokens? tokensOf(String server) =>
      McpTokens.decode(_secrets.mcpSecret(keyOf(server)));

  @override
  Future<void> keep(String server, McpTokens? tokens) =>
      _secrets.setMcpSecrets({keyOf(server): tokens?.encode()});
}
