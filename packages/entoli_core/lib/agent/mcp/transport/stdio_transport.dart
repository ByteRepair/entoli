import "dart:async";
import "dart:convert";

import "../../../model/log.dart";
import "../protocol/mcp_session.dart";

/// A program the app started for a local server: what the transport reads
/// and writes. The process itself is the platform's, which binds
/// [McpLaunch].
abstract interface class McpProcess {
  /// Its standard output, one message per line.
  Stream<String> get lines;

  /// Its standard error: the server's log, never an error by itself.
  Stream<String> get errors;

  void writeLine(String line);

  Future<void> closeInput();

  Future<int> get exitCode;

  /// SIGTERM, or SIGKILL where [force].
  void kill({bool force = false});
}

/// Starts the program of a local server.
typedef McpLaunch = Future<McpProcess> Function();

/// MCP over a local program's standard input and output: one program for
/// every request, started on the first, each answer told apart by its id.
class StdioMcpTransport implements McpTransport {
  StdioMcpTransport(this._launch, {required this.name});

  final McpLaunch _launch;

  /// The server's name, for its log lines.
  final String name;

  Future<McpProcess>? _process;

  /// Whether the program that knew the session has ended.
  var _sessionLost = false;

  /// How many handshakes the program was sent.
  var _handshakes = 0;
  var _closed = false;

  /// The requests not answered yet, by id, with the program each was sent to.
  final _open = <Object, ({McpProcess to, StreamController<Json> out})>{};

  /// How long a program is given to end on its own once its input closes,
  /// and again after SIGTERM.
  static const _grace = Duration(seconds: 2);

  Future<McpProcess> _started() => _process ??= _start();

  Future<McpProcess> _start() {
    _handshakes = 0;
    late final Future<McpProcess> starting;
    // Its output ends and it exits in either order, and by the second another
    // program may be running.
    void gone() {
      if (!identical(_process, starting)) return;
      _process = null;
      _sessionLost = true;
    }

    return starting = _launch().then((process) {
      process.lines.listen(
        (line) => _route(process, line),
        onDone: () {
          gone();
          _ended(
            const McpUnanswered("The server's program ended."),
            of: process,
          );
          unawaited(_awaitEnd(process));
        },
      );
      process.errors.listen(
        (text) => logDetail("mcp:$name", () => text.trim()),
      );
      process.exitCode.then((code) {
        gone();
        if (code != 0) logFailure("mcp", "$name's program exited with $code");
      });
      return process;
    });
  }

  void _route(McpProcess process, String line) {
    if (line.trim().isEmpty) return;
    final Object? decoded;
    try {
      decoded = jsonDecode(line);
    } on FormatException {
      logFailure("mcp", "$name wrote a line that is not JSON");
      return;
    }
    if (decoded is! Map) return;
    final message = decoded.cast<String, Object?>();
    // Told apart first: a server numbers its requests as it likes, so one may
    // carry the id of a request of ours.
    if (message["id"] != null && message["method"] != null) {
      // A program being closed has had its input closed already.
      if (_process != null) process.writeLine(jsonEncode(_answerTo(message)));
      return;
    }
    final meta = message["params"] is Map
        ? (message["params"] as Map)["_meta"]
        : null;
    final to =
        message["id"] ??
        (meta is Map ? meta["io.modelcontextprotocol/subscriptionId"] : null);
    final out = _open[to]?.out;
    if (out == null) return;
    out.add(message);
    if (message.containsKey("result") || message.containsKey("error")) {
      _open.remove(to);
      out.close();
    }
  }

  /// The answer to a [request] of the server's: a ping is answered, and
  /// nothing else is offered to it.
  static Json _answerTo(Json request) => {
    "jsonrpc": "2.0",
    "id": request["id"],
    if (request["method"] == "ping")
      "result": <String, Object?>{}
    else
      "error": {
        "code": McpRpcError.methodNotFound,
        "message": "Method not found",
      },
  };

  /// Fails the requests waiting on the program [of], or on any.
  void _ended(McpException why, {McpProcess? of}) =>
      _open.removeWhere((_, request) {
        if (of != null && request.to != of) return false;
        request.out
          ..addError(why)
          ..close();
        return true;
      });

  @override
  Stream<Json> send(McpOutgoing message) {
    late final StreamController<Json> out;
    void fail(McpException why) => out
      ..addError(why)
      ..close();
    out = StreamController<Json>(
      onListen: () async {
        if (_closed) {
          return fail(const McpConnectionError("The connection is closed."));
        }
        if (message.begins) {
          _sessionLost = false;
        } else if (_sessionLost && message.framing.keepsSession) {
          return fail(const McpSessionExpired());
        }
        final McpProcess process;
        try {
          process = await _started();
        } on Object catch (e) {
          return fail(
            McpConnectionError("The server's program would not start: $e"),
          );
        }
        if (message.begins) _handshakes++;
        if (message.isRequest) _open[message.id!] = (to: process, out: out);
        try {
          process.writeLine(jsonEncode(message.toJson()));
          if (!message.isRequest) await out.close();
        } on Object catch (e) {
          // It ended, and its exit is yet to be heard of.
          _open.remove(message.id);
          fail(McpUnanswered("The server's program ended: $e"));
        }
      },
      onCancel: () => _cancel(message, out),
    );
    return out.stream;
  }

  /// A request given up on before its answer is said to be cancelled, since
  /// one program carries every request and none of them can be closed. A
  /// handshake is not: no version lets it be cancelled.
  Future<void> _cancel(McpOutgoing message, StreamController<Json> out) async {
    if (_open[message.id]?.out != out) return;
    _open.remove(message.id);
    if (message.begins) return;
    final process = await _process;
    process?.writeLine(jsonEncode(message.cancellation.toJson()));
  }

  @override
  Future<bool> restart() async {
    if (_handshakes < 2) return false;
    await _stop(const McpRequestCancelled());
    return true;
  }

  @override
  Future<void> close() async {
    _closed = true;
    await _stop(const McpUnanswered("The server was closed."));
  }

  /// Ends the program: its input closed, then SIGTERM, then SIGKILL. What
  /// waits on it fails with [why].
  Future<void> _stop(McpException why) async {
    final starting = _process;
    _process = null;
    _ended(why);
    if (starting == null) return;
    final McpProcess process;
    try {
      process = await starting;
    } on Object {
      return; // It never started, which its request was told.
    }
    try {
      await process.closeInput();
    } on Object catch (e) {
      logFailure("mcp", "closing $name's input failed", e);
    }
    await _awaitEnd(process);
  }

  static Future<void> _awaitEnd(McpProcess process) async {
    for (final force in [false, true]) {
      final ended = await process.exitCode
          .then((_) => true)
          .timeout(_grace, onTimeout: () => false);
      if (ended) return;
      process.kill(force: force);
    }
  }
}
