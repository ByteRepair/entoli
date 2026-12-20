import "mcp_types.dart";

/// What went wrong reaching an MCP server, worded for the user and the model.
sealed class McpException implements Exception {
  const McpException();

  String get message;

  /// Whether a handshake that failed with this may have failed because of
  /// the protocol version it was made in. An older server has no one way to
  /// say so: it answers with an error of its choosing, a bare 4xx, or
  /// nothing, and may end. The specification reads them all as its era.
  bool get mayBeOfVersion => false;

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
  bool get mayBeOfVersion => true;

  @override
  String get message => "The server answered with error $code: $reason";
}

/// The server does not speak the protocol version this client does.
class McpUnsupportedVersion extends McpRpcError {
  const McpUnsupportedVersion(this.supported, {this.asked = const []})
    : super(McpRpcError.unsupportedVersion, "Unsupported protocol version");

  final List<String> supported;

  /// The versions it was asked in.
  final List<String> asked;

  @override
  String get message {
    final wanted = asked.isEmpty ? "the version asked for" : asked.join(" or ");
    return supported.isEmpty
        ? "The server does not speak MCP $wanted."
        : "The server speaks MCP ${supported.join(", ")}, not $wanted.";
  }
}

/// The server is of the stateless era and speaks no version of it that this
/// client does. The specification has it asked in no older one.
class McpNoSharedVersion extends McpUnsupportedVersion {
  const McpNoSharedVersion(super.supported, {super.asked});

  @override
  bool get mayBeOfVersion => false;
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
  bool get mayBeOfVersion => switch (status) {
    // A timeout and a rate limit pass, whatever version was asked in.
    null || 408 || 429 => false,
    final status => status >= 400 && status < 500,
  };
}

/// The server was reached and never answered: it stayed silent too long, or
/// ended instead.
class McpUnanswered extends McpConnectionError {
  const McpUnanswered(super.message);

  @override
  bool get mayBeOfVersion => true;
}

/// The server stayed silent too long. It may only be slow, so this says less
/// of the version it was asked in than any answer does.
class McpTimedOut extends McpUnanswered {
  const McpTimedOut(super.message);
}

/// A request stopped before its answer, because nobody waits for it.
class McpRequestCancelled extends McpException {
  const McpRequestCancelled();

  @override
  String get message => "The request was stopped.";
}
