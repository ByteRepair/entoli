import "dart:async";

import "../../model/link_launcher.dart";
import "../../model/log.dart" show logFailure;
import "../connectors/connector.dart";
import "protocol/mcp_protocols.dart";
import "protocol/mcp_session.dart";
import "../../model/mcp_server_config.dart";

/// How a server is reached: the platform's, since a local server is a
/// process and a remote one may want a sign-in.
abstract interface class McpTransports {
  /// Whether this device starts local servers: the desktops do, the phones
  /// do not.
  bool get runsLocal;

  /// A transport to [server], or null where this device cannot reach it.
  McpTransport? transportTo(McpServerConfig server);
}

/// Where a connection to a server stands, for its page and its turns.
sealed class McpStatus {
  const McpStatus();
}

/// Not connected yet: no turn has loaded its skill, nor the page asked.
class McpIdle extends McpStatus {
  const McpIdle();
}

class McpConnecting extends McpStatus {
  const McpConnecting();
}

class McpConnected extends McpStatus {
  const McpConnected(this.discovery);

  final McpDiscovery discovery;
}

/// The server wants the user to sign in, on its page in Settings.
class McpNeedsSignIn extends McpStatus {
  const McpNeedsSignIn(this.needed);

  /// What the server said when it refused.
  final McpSignInNeeded needed;

  String? get reason => needed.reason;
}

class McpFailed extends McpStatus {
  const McpFailed(this.message);

  final String message;
}

/// One server, connected on first use and kept: its session, what it was
/// last heard to offer, and where it stands.
class McpConnection {
  McpConnection(this.config, this._transports, this._client);

  final McpServerConfig config;
  final McpTransports _transports;
  final McpClientInfo _client;

  Future<McpSession>? _session;
  StreamSubscription<McpList>? _changes;
  var _closed = false;

  /// The tools as last listed, or null before they have been.
  List<McpToolInfo>? tools;

  McpStatus _status = const McpIdle();
  final _statuses = StreamController<McpStatus>.broadcast();

  McpStatus get status => _status;

  /// Each change of [status], for a page drawing it.
  Stream<McpStatus> get statuses => _statuses.stream;

  void _set(McpStatus status) {
    _status = status;
    if (!_statuses.isClosed) _statuses.add(status);
  }

  /// The session, connecting where there is none yet. A failure is the
  /// status, and the next call tries again.
  Future<McpSession> session() => _session ??= _connect();

  Future<McpSession> _connect() async {
    _set(const McpConnecting());
    try {
      final session = await const McpNegotiator().connect(() {
        if (_closed) throw const McpConnectionError("The server was closed.");
        final transport = _transports.transportTo(config);
        if (transport == null) {
          throw const McpConnectionError(
            "This device does not run local MCP servers.",
          );
        }
        return transport;
      }, _client);
      if (_closed) {
        await session.close();
        throw const McpConnectionError("The server was closed.");
      }
      _changes = session.changes.listen((list) {
        if (list == McpList.tools) tools = null;
      });
      _set(McpConnected(session.discovery));
      return session;
    } on Object catch (e) {
      _session = null;
      final failure = _unreadable(e);
      _set(
        failure is McpSignInNeeded
            ? McpNeedsSignIn(failure)
            : McpFailed(failure.message),
      );
      if (identical(failure, e)) rethrow;
      throw failure;
    }
  }

  /// [request] on the session, with a sign-in the server asks for in the
  /// middle of it marked on the status. A session the server has ended is
  /// started again and the request sent once more.
  Future<T> use<T>(Future<T> Function(McpSession session) request) async {
    for (var attempt = 0; ; attempt++) {
      final session = await this.session();
      _uses.update(session, (count) => count + 1, ifAbsent: () => 1);
      try {
        return await request(session);
      } on McpSessionExpired {
        if (attempt > 0 || _closed) rethrow;
        await _renew(session);
      } on McpSignInNeeded catch (e) {
        _set(McpNeedsSignIn(e));
        rethrow;
      } on McpException {
        rethrow;
      } on Object catch (e) {
        throw _unreadable(e);
      } finally {
        _release(session);
      }
    }
  }

  /// How many [use]s each session is in the middle of.
  final _uses = <McpSession, int>{};

  /// Sessions renewed while in use, closed once nothing is: closing one
  /// sooner would fail its other requests, which are to be sent again too.
  final _expired = <McpSession>{};

  void _release(McpSession session) {
    final left = _uses[session]! - 1;
    if (left > 0) {
      _uses[session] = left;
      return;
    }
    _uses.remove(session);
    if (_expired.remove(session)) unawaited(_closeExpired(session));
  }

  static Future<void> _closeExpired(McpSession session) async {
    try {
      await session.close();
    } on Object catch (e) {
      logFailure("mcp", "closing an expired session failed", e);
    }
  }

  Future<McpSession>? _renewing;

  /// Starts a fresh session where [expired] is the connection's current one;
  /// another caller asking at the same time shares the renewal.
  Future<McpSession> _renew(McpSession expired) =>
      _renewing ??= _renewSession(expired);

  Future<McpSession> _renewSession(McpSession expired) async {
    try {
      if (!identical(await _session, expired)) return await session();
      _session = null;
      _expired.add(expired);
      return await session();
    } finally {
      _renewing = null;
    }
  }

  /// [error] as an [McpException]: a server's answer of a shape nothing
  /// expected throws whatever reading it threw.
  static McpException _unreadable(Object error) => error is McpException
      ? error
      : McpConnectionError("The server's answer could not be read: $error");

  /// The tools, listed again where the list is not kept.
  Future<List<McpToolInfo>> listTools() async {
    final session = await this.session();
    final listed = session.discovery.capabilities.tools
        ? await use((s) => s.tools())
        : const <McpToolInfo>[];
    return tools = listed;
  }

  Future<void> close() async {
    _closed = true;
    await _changes?.cancel();
    final session = _session;
    _session = null;
    try {
      await (await session)?.close();
    } on McpException {
      // It never connected: nothing to close.
    }
    _set(const McpIdle());
    await _statuses.close();
  }
}

/// An MCP server as a turn's connector: what its tools need of it.
abstract class McpConnector extends Connector {
  McpConnection get connection;

  /// Whether the turn has the user to ask: an unattended one tells the
  /// server it can ask nothing, so it never does.
  bool get attended;

  /// Where a page the server asks the user to visit is opened.
  LinkLauncher get launcher;

  String get name => connection.config.name;
}

/// A device that reaches no server: where nothing binds transports.
class NoMcpTransports implements McpTransports {
  const NoMcpTransports();

  @override
  bool get runsLocal => false;

  @override
  McpTransport? transportTo(McpServerConfig server) => null;
}
