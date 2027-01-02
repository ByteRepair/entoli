import "dart:async";
import "dart:convert";

import "package:entoli_core/agent/llm/llm_client.dart";
import "package:entoli_core/model/log.dart";

/// A JSON-RPC 2.0 connection to Copilot CLI's headless server, framed the way
/// the language server protocol frames one: a `Content-Length` header, an empty
/// line, then that many bytes of message. Nothing follows the message — no
/// line ending — which is why a frame is cut out of the bytes a program
/// printed rather than read a line at a time.
///
/// The connection is only the protocol: writing a message is Entoli's [send],
/// and what comes back arrives through [receive].
class CopilotRpc {
  CopilotRpc({required this.send});

  /// Writes one framed message to the program.
  final void Function(String frame) send;

  /// What the program said that answers no request of Entoli's: `session.event`
  /// and the rest.
  void Function(String method, Map<String, dynamic> params)? onEvent;

  /// How long a request is waited on unless the caller says otherwise: long
  /// enough for a server that has just started, short enough that one which
  /// will not answer is not a hang.
  static const answerWithin = Duration(seconds: 60);

  /// The version this speaks: `session.create`'s system message replacement,
  /// its MCP servers and its event stream are what 4 has.
  static const protocol = 4;

  var _nextId = 0;
  final _waiting = <int, Completer<Object?>>{};

  /// [message] as it came in, decoded: a response to one of Entoli's requests,
  /// a notification, or a request of the program's.
  void receive(Map<String, dynamic> message) {
    final method = message["method"];
    final id = message["id"];
    if (method == null) {
      _answered(id, message);
    } else if (id == null) {
      final params = message["params"];
      onEvent?.call(
        "$method",
        params is Map<String, dynamic> ? params : const <String, dynamic>{},
      );
    } else {
      // Nothing the program may ask of Entoli is answered here: its
      // permissions are allow-all and its tools are Entoli's over the bridge.
      send(
        frame({
          "jsonrpc": "2.0",
          "id": id,
          "error": {
            "code": -32601,
            "message": "Entoli does not answer $method",
          },
        }),
      );
    }
  }

  void _answered(Object? id, Map<String, dynamic> message) {
    final waiting = id is num ? _waiting.remove(id.toInt()) : null;
    if (waiting == null) return;
    final error = message["error"];
    if (error != null) {
      waiting.completeError(CopilotRefused(why(error), error));
    } else {
      waiting.complete(message["result"]);
    }
  }

  /// What a refused request said: [error]'s message, or the code where it
  /// named no message.
  static String why(Object? error) => switch (error) {
    {"message": final String message} when message.isNotEmpty => message,
    {"message": final String message, "code": final code} => "$message ($code)",
    {"code": final code} => "It refused the request ($code)",
    _ => "$error",
  };

  /// The handshake its server opens with: the protocol version both speak.
  Future<void> connect() async {
    final answer = await request("connect", const {});
    final version = answer is Map ? answer["protocolVersion"] : null;
    if (version is! num) {
      throw const LlmException("It named no protocol version");
    }
    if (version < protocol) {
      throw LlmException(
        "It speaks protocol $version, and Entoli needs $protocol. "
        "Update Copilot CLI.",
      );
    }
  }

  /// [method] asked with [params] and its answer waited on for [within]; null
  /// waits as long as it takes, which is what a turn does.
  Future<Object?> request(
    String method,
    Map<String, dynamic> params, {
    Duration? within = answerWithin,
  }) {
    final id = ++_nextId;
    final done = Completer<Object?>();
    _waiting[id] = done;
    send(
      frame({"jsonrpc": "2.0", "id": id, "method": method, "params": params}),
    );
    if (within == null) return done.future;
    return done.future.timeout(
      within,
      onTimeout: () {
        _waiting.remove(id);
        throw LlmException("It did not answer $method");
      },
    );
  }

  /// The connection is over: everything still waited on fails with [reason].
  void gone(String reason) {
    for (final waiting in _waiting.values) {
      waiting.completeError(LlmException(reason));
    }
    _waiting.clear();
  }

  /// [message] framed: the `Content-Length` is the message's bytes, not its
  /// characters.
  static String frame(Map<String, dynamic> message) {
    final body = jsonEncode(message);
    return "Content-Length: ${utf8.encode(body).length}\r\n"
        "Content-Type: application/vscode-jsonrpc; charset=utf-8\r\n"
        "\r\n"
        "$body";
  }
}

/// Cuts the messages out of what a program printed, as it printed them: a
/// `Content-Length`, whose number is the message's bytes rather than its
/// characters, an empty line, then that many bytes.
class MessageFrames {
  MessageFrames(this.onMessage);

  /// Each message as it arrives whole.
  final void Function(Map<String, dynamic> message) onMessage;

  /// What has been printed that is not yet a whole message.
  final _printed = <int>[];

  static const _headerEnd = [13, 10, 13, 10];

  /// [chunk] as the program printed it.
  void add(List<int> chunk) {
    _printed.addAll(chunk);
    while (true) {
      final at = _find(_headerEnd);
      if (at < 0) return;
      final length = _lengthOf(_printed.sublist(0, at));
      final start = at + _headerEnd.length;
      if (length == null) {
        // Headers that name no length are no frame of this protocol's: what
        // came before them is nothing to read.
        _printed.removeRange(0, start);
        continue;
      }
      if (_printed.length < start + length) return;
      final body = _printed.sublist(start, start + length);
      _printed.removeRange(0, start + length);
      if (_messageOf(body) case final message?) onMessage(message);
    }
  }

  /// Where [needle] first is in what has been printed, or -1.
  int _find(List<int> needle) {
    for (var i = 0; i <= _printed.length - needle.length; i++) {
      var same = true;
      for (var j = 0; j < needle.length; j++) {
        if (_printed[i + j] != needle[j]) {
          same = false;
          break;
        }
      }
      if (same) return i;
    }
    return -1;
  }

  /// What the `Content-Length` of these header lines says, or null where none
  /// names one.
  static int? _lengthOf(List<int> headers) {
    for (final line in latin1.decode(headers).split("\r\n")) {
      final colon = line.indexOf(":");
      if (colon < 0) continue;
      final name = line.substring(0, colon).trim().toLowerCase();
      if (name != "content-length") continue;
      return int.tryParse(line.substring(colon + 1).trim());
    }
    return null;
  }

  static Map<String, dynamic>? _messageOf(List<int> body) {
    final Object? message;
    try {
      message = jsonDecode(utf8.decode(body));
    } on FormatException {
      // Not the runtime's own output, and its contents are the conversation.
      logFailure("llm", "a frame from Copilot CLI would not parse");
      return null;
    }
    return message is Map<String, dynamic> ? message : null;
  }
}

/// A request Copilot refused, with the error object its runtime answered: what
/// it says about an account it has none for is in there, not in the message.
class CopilotRefused extends LlmException {
  CopilotRefused(super.message, this.error);

  /// The JSON-RPC error object: its `code`, `message` and the runtime's own
  /// `data`.
  final Object? error;

  /// Whether it refused for want of an account, so nothing was sent: the
  /// runtime's `no_account`, and the `authentication` errors beside it.
  bool get noAccount =>
      noAccountIn(error is Map ? (error as Map)["data"] : null);

  /// Whether [fields] — a refusal's `data`, or a session error's own — says
  /// the account answers nothing.
  static bool noAccountIn(Object? fields) =>
      fields is Map &&
      (fields["errorCode"] == "no_account" ||
          fields["errorType"] == "authentication");
}
