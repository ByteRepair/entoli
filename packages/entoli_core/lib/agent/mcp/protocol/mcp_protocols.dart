import "dart:async";

import "package:collection/collection.dart";

import "../../../model/log.dart" show logFailure;
import "mcp_2025.dart";
import "mcp_2026.dart";
import "mcp_session.dart";

/// The versions this build speaks, the one it prefers first. Another
/// version is another [McpProtocol] here, and nothing above it changes.
const List<McpProtocol> mcpProtocols = [Mcp2026Protocol(), Mcp2025Protocol()];

/// The session agreed on with a server, and whether its version is
/// [worthRemembering] for the next connection: the server refused every one
/// preferred to it, or answered the preferred one late. One only silent in
/// those may speak them yet.
typedef McpAgreement = ({McpSession session, bool worthRemembering});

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
  /// on. [known] is the version the server is known to have spoken: it is
  /// asked first, and no other while that is unanswered.
  Future<McpAgreement> connect(
    McpTransport transport,
    McpClientInfo client, {
    String? known,
  }) async {
    final negotiation = _Negotiation(transport, client);
    try {
      final session = await negotiation.agree(protocols, known: known);
      final newer = protocols.takeWhile((p) => p.version != session.version);
      return (
        session: session,
        worthRemembering: newer.isEmpty
            ? negotiation.movedOnFrom(session.version)
            : newer.every(negotiation.refused),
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

  /// Whether the server was so slow to answer [version] that it was asked in
  /// another after it.
  bool movedOnFrom(String version) =>
      _attempts.last.protocol.version != version;

  /// Whether the server turned [protocol] down, rather than not answering.
  bool refused(McpProtocol protocol) => _attempts.any(
    (attempt) => attempt.protocol == protocol && attempt.refused,
  );

  /// A session in the first of [protocols] that the server agrees to, the
  /// [known] version asked before the rest.
  Future<McpSession> agree(List<McpProtocol> protocols, {String? known}) async {
    final order = [
      ...protocols.where((protocol) => protocol.version == known),
      ...protocols.where((protocol) => protocol.version != known),
    ];
    try {
      for (final protocol in order) {
        final alone = protocol.opensAlone || protocol.version == known;
        final patience = alone || protocol == order.last ? null : _patience;
        var attempt = await _ask(protocol, patience);
        if (!_outcome.isCompleted &&
            attempt.mayBeUpset &&
            await _transport.restart()) {
          attempt = await _ask(protocol, patience);
        }
        // Still unanswered, one asked alone lets nothing else be asked.
        if (_outcome.isCompleted || (alone && !attempt.refused)) break;
      }
      await _outcomeOr(Future.wait([for (final a in _attempts) a.ended]));
      if (!_outcome.isCompleted) throw _mostTelling();
      return await _settle(await _outcome.future);
    } finally {
      for (final attempt in _attempts) {
        attempt.abandon();
      }
    }
  }

  /// The session of [agreed], begun again on a new program where the server
  /// was meanwhile asked in a version that commits it to that one.
  Future<McpSession> _settle(_Attempt agreed) async {
    final committed = _attempts
        .skip(_attempts.indexOf(agreed) + 1)
        .any((attempt) => attempt.protocol.opensAlone);
    return committed && await _transport.restart()
        ? await agreed.protocol.connect(_transport, _client)
        : agreed.session!;
  }

  /// Asks in [protocol], and waits until that ends or another attempt is
  /// agreed to, for no longer than [patience].
  Future<_Attempt> _ask(McpProtocol protocol, Duration? patience) async {
    final attempt = _Attempt(protocol, _transport, _client);
    _attempts.add(attempt);
    final done = _outcomeOr(
      attempt.ended.then((_) {
        if (_outcome.isCompleted) return;
        if (attempt.session != null) _outcome.complete(attempt);
        if (attempt.verdict == McpVerdict.failed) {
          _outcome.completeError(_worded(attempt.failure!));
        }
      }),
    );
    await (patience == null ? done : done.timeout(patience, onTimeout: () {}));
    return attempt;
  }

  /// Waits for [ended] or the outcome, whichever is first, and throws where
  /// the outcome is a failure.
  Future<void> _outcomeOr(Future<void> ended) =>
      Future.any([_outcome.future, ended]);

  /// What the server last said of itself, which is of a program started over
  /// where there was one; or, where it only turned versions down, that none is
  /// shared.
  Object _mostTelling() {
    final failures = [for (final attempt in _attempts) ?attempt.failure];
    return failures.lastWhereOrNull(
          (e) => switch (e) {
            McpRequestCancelled() || McpUnsupportedVersion() => false,
            McpRpcError(:final code) => code != McpRpcError.methodNotFound,
            _ => true,
          },
        ) ??
        _worded(
          failures.whereType<McpUnsupportedVersion>().firstOrNull ??
              const McpUnsupportedVersion([]),
        );
  }

  /// [failure], saying which versions were asked where the server speaks none.
  Object _worded(Object failure) => failure is! McpUnsupportedVersion
      ? failure
      : McpNoSharedVersion(
          failure.supported,
          asked: {for (final a in _attempts) a.protocol.version}.toList(),
        );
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

  /// What its failure says of the version, or null where it has not failed.
  McpVerdict? get verdict => switch (failure) {
    null => null,
    final McpException e => protocol.verdictOn(e),
    _ => McpVerdict.failed,
  };

  bool get refused => verdict == McpVerdict.refused;

  /// Whether the version asked before this one may be what had it refused. A
  /// server that says which versions it speaks is in order.
  bool get mayBeUpset => refused && failure is! McpUnsupportedVersion;

  /// Stops waiting for an answer, where there is none yet.
  void abandon() {
    if (!_abandoned.isCompleted) _abandoned.complete();
  }
}
