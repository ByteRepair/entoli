import "dart:async";

import "package:collection/collection.dart";

import "../../../model/log.dart" show logFailure;
import "mcp_2025.dart";
import "mcp_2026.dart";
import "mcp_session.dart";

/// The versions this build speaks, the one it prefers first. Another
/// version is another [McpProtocol] here, and nothing above it changes.
const List<McpProtocol> mcpProtocols = [Mcp2026Protocol(), Mcp2025Protocol()];

/// The session agreed on with a server, and whether the server refused every
/// version preferred to its own. One that was only slow to answer them may
/// speak them yet.
typedef McpAgreement = ({McpSession session, bool newerRefused});

/// Finds the version a server speaks: asks in each over the same transport
/// until one is answered, as the specification has a client do.
class McpNegotiator {
  const McpNegotiator([this.protocols = mcpProtocols]);

  /// One that asks in [version] alone, or in every version where it is null
  /// or not one this build speaks.
  factory McpNegotiator.speaking(String? version) {
    final chosen = mcpProtocols.where((p) => p.version == version).toList();
    return McpNegotiator(chosen.isEmpty ? mcpProtocols : chosen);
  }

  final List<McpProtocol> protocols;

  /// A session over [transport], which is closed where no version is agreed
  /// on. [first] is the version to begin with, where the server is known to
  /// have spoken it.
  Future<McpAgreement> connect(
    McpTransport transport,
    McpClientInfo client, {
    String? first,
  }) async {
    final negotiation = _Negotiation(transport, client);
    try {
      final agreed = await negotiation.agree([
        ...protocols.where((protocol) => protocol.version == first),
        ...protocols.where((protocol) => protocol.version != first),
      ]);
      final newer = protocols.takeWhile((p) => p != agreed.protocol);
      return (
        session: agreed.session!,
        newerRefused: newer.isNotEmpty && newer.every(negotiation.refused),
      );
    } on Object {
      await _close(transport);
      rethrow;
    }
  }

  static Future<void> _close(McpTransport transport) async {
    try {
      await transport.close();
    } on Object catch (e) {
      logFailure("mcp", "closing a transport nothing was agreed on failed", e);
    }
  }
}

/// One server being asked which version it speaks.
class _Negotiation {
  _Negotiation(this._transport, this._client);

  final McpTransport _transport;
  final McpClientInfo _client;

  final _attempts = <_Attempt>[];

  /// The attempt the server agreed to, or the failure no other version mends.
  final _outcome = Completer<_Attempt>();

  /// How long a silent server has before it is asked in the next version too.
  /// The first stays open, so one that was only slow to start still answers
  /// it.
  static const _patience = Duration(seconds: 10);

  /// Whether the server turned [protocol] down, rather than not answering.
  bool refused(McpProtocol protocol) => _attempts.any(
    (attempt) => attempt.protocol == protocol && attempt.refused,
  );

  /// The first attempt in [order] that the server agrees to.
  Future<_Attempt> agree(List<McpProtocol> order) async {
    try {
      for (final protocol in order) {
        final patience = protocol == order.last || protocol.opensAlone
            ? null
            : _patience;
        var attempt = await _ask(protocol, patience);
        // It may have been the version asked before this one that upset it.
        if (!_outcome.isCompleted &&
            attempt.refused &&
            await _transport.restart()) {
          attempt = await _ask(protocol, patience);
        }
        if (_outcome.isCompleted) return await _settle(await _outcome.future);
        // Still unanswered, so nothing else may be asked.
        if (protocol.opensAlone && !attempt.refused) break;
      }
      await _heard(Future.wait([for (final a in _attempts) a.ended]));
      if (_outcome.isCompleted) return await _settle(await _outcome.future);
      throw _mostTelling([for (final protocol in order) protocol.version]);
    } finally {
      for (final attempt in _attempts) {
        attempt.abandon();
      }
    }
  }

  /// [agreed], begun again on a program asked in nothing else where the server
  /// was asked in a later version meanwhile: an older version's handshake
  /// commits the program to that version.
  Future<_Attempt> _settle(_Attempt agreed) async {
    if (agreed == _attempts.last || !await _transport.restart()) return agreed;
    final again = _Attempt(agreed.protocol, _transport, _client);
    _attempts.add(again);
    await again.ended;
    if (again.failure case final failure?) throw failure;
    return again;
  }

  /// Asks in [protocol], and waits until that ends or another attempt is
  /// agreed to, for no longer than [patience].
  Future<_Attempt> _ask(McpProtocol protocol, Duration? patience) async {
    final attempt = _Attempt(protocol, _transport, _client);
    _attempts.add(attempt);
    final heard = _heard(
      attempt.ended.then((_) {
        if (_outcome.isCompleted) return;
        if (attempt.session != null) _outcome.complete(attempt);
        if (attempt.conclusive) _outcome.completeError(attempt.failure!);
      }),
    );
    await (patience == null
        ? heard
        : heard.timeout(patience, onTimeout: () {}));
    return attempt;
  }

  Future<void> _heard(Future<void> ended) =>
      Future.any([_outcome.future, ended]);

  /// What the server last said of itself, which is of a program started over
  /// where there was one; or, where it only turned versions down, which were
  /// [asked].
  McpException _mostTelling(List<String> asked) {
    final failures = [
      for (final attempt in _attempts)
        if (attempt.failure case final McpException e
            when e is! McpRequestCancelled)
          e,
    ];
    final unsupported = failures.whereType<McpUnsupportedVersion>();
    return failures.lastWhereOrNull(
          (e) =>
              e is! McpUnsupportedVersion &&
              !(e is McpRpcError && e.code == McpRpcError.methodNotFound),
        ) ??
        McpUnsupportedVersion(
          unsupported.firstOrNull?.supported ?? const [],
          asked: asked,
        );
  }
}

/// One version asked of the server, and what came of it.
class _Attempt {
  _Attempt(this.protocol, McpTransport transport, McpClientInfo client) {
    ended = protocol
        .connect(transport, client, cancel: _abandoned.future)
        .then<void>(
          (session) => this.session = session,
          onError: (Object error) => failure = error,
        );
  }

  final McpProtocol protocol;
  final _abandoned = Completer<void>();

  /// Completes once [session] or [failure] is known, and never fails.
  late final Future<void> ended;
  McpSession? session;
  Object? failure;

  /// Whether the server turned the version down, which silence does not say.
  bool get refused => switch (failure) {
    McpTimedOut() => false,
    final McpException e => e.mayBeOfVersion,
    _ => false,
  };

  /// Whether it failed in a way another version would too.
  bool get conclusive => switch (failure) {
    null || McpRequestCancelled() => false,
    final McpException e => !e.mayBeOfVersion,
    _ => true,
  };

  /// Stops waiting for an answer, where there is none yet.
  void abandon() {
    if (!_abandoned.isCompleted) _abandoned.complete();
  }
}
