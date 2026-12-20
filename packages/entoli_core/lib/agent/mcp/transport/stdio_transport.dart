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
  final _open = <Object, StreamController<Json>>{};

  /// How long a program is given to end on its own once its input closes,
  /// and again after SIGTERM.
  static const _grace = Duration(seconds: 2);

  Future<McpProcess> _started() => _process ??= _launch().then((process) {
    process.lines.listen(
      (line) => _route(process, line),
      onDone: () => _ended("The server's program ended."),
    );
    process.errors.listen((text) => logDetail("mcp:$name", () => text.trim()));
    process.exitCode.then((code) {
      _process = null;
      _sessionLost = true;
      if (code != 0) logFailure("mcp", "$name's program exited with $code");
    });
    return process;
  });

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
    final out = _open[to];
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

  void _ended(String why) {
    for (final out in _open.values) {
      out.addError(McpUnanswered(why));
      out.close();
    }
    _open.clear();
  }

  @override
  Stream<Json> send(McpOutgoing message) {
    late final StreamController<Json> out;
    out = StreamController<Json>(
      onListen: () async {
        if (message.begins) {
          _sessionLost = false;
        } else if (_sessionLost && message.framing.keepsSession) {
          out.addError(const McpSessionExpired());
          await out.close();
          return;
        }
        try {
          final process = await _started();
          if (message.isRequest) _open[message.id!] = out;
          process.writeLine(jsonEncode(message.toJson()));
          if (!message.isRequest) await out.close();
        } on Object catch (e) {
          out.addError(
            McpConnectionError("The server's program would not start: $e"),
          );
          await out.close();
        }
      },
      onCancel: () => _cancel(message, out),
    );
    return out.stream;
  }

  /// A request given up on before its answer is said to be cancelled, since
  /// one program carries every request and none of them can be closed.
  Future<void> _cancel(McpOutgoing message, StreamController<Json> out) async {
    if (_open[message.id] != out) return;
    _open.remove(message.id);
    final process = await _process;
    process?.writeLine(jsonEncode(message.cancellation.toJson()));
  }

  /// Ends the program: its input closed, then SIGTERM, then SIGKILL.
  @override
  Future<void> close() async {
    final starting = _process;
    _process = null;
    _ended("The server was closed.");
    if (starting == null) return;
    final process = await starting;
    await process.closeInput();
    for (final force in [false, true]) {
      final ended = await process.exitCode
          .then((_) => true)
          .timeout(_grace, onTimeout: () => false);
      if (ended) return;
      process.kill(force: force);
    }
  }
}
