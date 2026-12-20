import "mcp_types.dart";

/// What a failed handshake says of the protocol version it was made in.
enum McpVerdict {
  /// The server turned the version down.
  refused,

  /// It said nothing: it may only be slow.
  silent,

  /// It failed as it would have in any version.
  failed,
}

/// What went wrong reaching an MCP server, worded for the user and the model.
sealed class McpException implements Exception {
  const McpException();

  String get message;

  /// What a handshake that failed with this says of the version it was made
  /// in, which an [McpProtocol] may read otherwise of its own. An older server
  /// has no one way to refuse: it answers with an error of its choosing, a
  /// bare 4xx, or nothing, and may end.
  McpVerdict get verdict => McpVerdict.failed;

  @override
  String toString() => message;
}

/// A JSON-RPC error the server answered with.
class McpRpcError extends McpException {
  const McpRpcError(this.code, this.reason, [this.data]);

  /// The error in a response's `error` object.
  factory McpRpcError.fromJson(Json json) {
    final code = jsonAs<int>(json["code"]) ?? 0;
    final reason = jsonAs<String>(json["message"]) ?? "";
    final data = json["data"];
    if (code == McpRpcError.unsupportedVersion && data is Map) {
      return McpUnsupportedVersion([
        if (data["supported"] case final List versions)
          for (final version in versions) "$version",
      ]);
    }
    return McpRpcError(code, reason, data);
  }

  static const methodNotFound = -32601;
  static const invalidParams = -32602;
  static const headerMismatch = -32020;
  static const unsupportedVersion = -32022;

  final int code;
  final String reason;
  final Object? data;

  @override
  McpVerdict get verdict => McpVerdict.refused;

  @override
  String get message => "The server answered with error $code: $reason";
}

/// The server does not speak the protocol version it was asked in, and may
/// name those it does.
class McpUnsupportedVersion extends McpRpcError {
  const McpUnsupportedVersion(this.supported)
    : super(McpRpcError.unsupportedVersion, "Unsupported protocol version");

  final List<String> supported;
}

/// The server speaks none of the versions it was asked in.
class McpNoSharedVersion extends McpException {
  const McpNoSharedVersion(this.supported, {required this.asked});

  /// The versions the server named, where it named any.
  final List<String> supported;
  final List<String> asked;

  @override
  String get message => supported.isEmpty
      ? "The server does not speak MCP ${asked.join(" or ")}."
      : "The server speaks MCP ${supported.join(", ")}, "
            "not ${asked.join(" or ")}.";
}

/// The server wants a sign-in this client cannot give without the user.
class McpSignInNeeded extends McpException {
  const McpSignInNeeded([this.reason, this.resourceMetadata, this.scope]);

  final String? reason;

  /// Where the server's refusal said its sign-in is described, and what it
  /// asked for: for the sign-in the user starts on its page.
  final String? resourceMetadata;
  final String? scope;

  /// This, saying where the sign-in is described and what it asks for.
  McpSignInNeeded pointingTo(String? resourceMetadata, String? scope) =>
      McpSignInNeeded(reason, resourceMetadata, scope);

  @override
  String get message =>
      "The server needs you to sign in again on Settings > MCP"
      "${reason == null ? "" : ": $reason"}.";
}

/// A sign-in that cannot go on, worded for the user.
class McpSignInFailed extends McpException {
  const McpSignInFailed(this.message);

  @override
  final String message;
}

/// The server no longer knows the session a request was sent in: it answered
/// 404 over HTTP, or its program was started again.
class McpSessionExpired extends McpException {
  const McpSessionExpired();

  @override
  String get message => "The server ended the session.";
}

/// The server could not be reached, or answered with something that is not
/// MCP.
class McpConnectionError extends McpException {
  const McpConnectionError(this.message, {this.status});

  @override
  final String message;

  /// The HTTP status the server answered with, where that is what failed.
  final int? status;

  @override
  McpVerdict get verdict => switch (status) {
    // A timeout and a rate limit pass, whatever version was asked in.
    null || 408 || 429 => McpVerdict.failed,
    final status when status >= 400 && status < 500 => McpVerdict.refused,
    _ => McpVerdict.failed,
  };
}

/// The server was reached and never answered: it stayed silent too long, or
/// ended instead.
class McpUnanswered extends McpConnectionError {
  const McpUnanswered(super.message);

  @override
  McpVerdict get verdict => McpVerdict.refused;
}

/// The server stayed silent too long.
class McpTimedOut extends McpUnanswered {
  const McpTimedOut(super.message);

  @override
  McpVerdict get verdict => McpVerdict.silent;
}

/// A request stopped before its answer, because nobody waits for it.
class McpRequestCancelled extends McpException {
  const McpRequestCancelled();

  @override
  McpVerdict get verdict => McpVerdict.silent;

  @override
  String get message => "The request was stopped.";
}
