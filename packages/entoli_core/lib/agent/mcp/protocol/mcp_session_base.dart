import "dart:async";

import "package:flutter/foundation.dart" show protected;

import "../../../model/log.dart" show logFailure;
import "mcp_session.dart";

/// What the protocol versions share: the JSON-RPC exchange, the lists, the
/// tools, prompts and resources, and the copy of a list kept for as long as
/// the server says it stays fresh. What differs by version is how the session
/// begins and how its requests are framed.
abstract class McpSessionBase implements McpSession {
  McpSessionBase(this.transport, this.client);

  @protected
  final McpTransport transport;
  @protected
  final McpClientInfo client;

  /// The client as it travels in each request, built once.
  @protected
  late final Json clientJson = client.toJson();

  /// How this version frames its messages.
  @protected
  McpFraming get framing;

  /// The protocol version this session speaks.
  @protected
  String get version => framing.version;

  var _nextId = 0;
  var _closed = false;
  var _generation = 0;

  McpDiscovery? _discovery;
  final _changes = StreamController<McpList>.broadcast();
  final _lists = <McpList, _Fresh<Object>>{};

  /// The change subscription the 2026 version keeps open, which [close]
  /// cancels with the rest.
  @protected
  StreamSubscription<Json>? listening;

  /// How long a request waits for its answer: a tool may take its time, a
  /// list should not.
  @protected
  static const callTimeout = Duration(minutes: 10);
  @protected
  static const listTimeout = Duration(seconds: 60);

  /// How many times a request is sent again with what the server asked for,
  /// before it is given up on as a loop.
  static const _maxRounds = 8;

  /// A list of more pages than this is a server that never ends one.
  static const _maxPages = 100;

  @override
  McpDiscovery get discovery =>
      _discovery ?? (throw StateError("The session has not begun."));

  /// Records what the handshake found, once.
  @protected
  void discovered(McpDiscovery value) => _discovery = value;

  /// The handshake [method], a method the server does not know — or whose
  /// version it rejects before reading — meaning it does not speak this
  /// version.
  @protected
  Future<Json> handshake(String method, Json params) async {
    try {
      return await request(method, params);
    } on McpRpcError catch (e) {
      if (e.code == McpRpcError.methodNotFound ||
          e.code == McpRpcError.headerMismatch ||
          e.code == McpRpcError.unsupportedVersion) {
        throw const McpUnsupportedVersion([]);
      }
      rethrow;
    } on McpConnectionError catch (e) {
      // A 2025-06-18 server rejects an unknown MCP-Protocol-Version header
      // with 400 before reading the method.
      if (e.status == 400) throw const McpUnsupportedVersion([]);
      rethrow;
    }
  }

  /// Records the discovery [result] of a handshake that answered [versions].
  @protected
  void discoveredFrom(
    Json result, {
    required List<String> versions,
    required Object? server,
  }) {
    discovered(
      McpDiscovery(
        versions: versions,
        capabilities: McpCapabilities.fromJson(
          jsonObject(result["capabilities"]),
        ),
        server: server is Map
            ? McpServerInfo.fromJson(server.cast<String, Object?>())
            : null,
        instructions: jsonAs<String>(result["instructions"]),
      ),
    );
  }

  /// Begins the session: the handshake, called once by its protocol before
  /// the session is handed out.
  Future<void> begin();

  /// This session, begun, or with its transport closed again where [begin]
  /// fails: the protocol owns the transport it is handed.
  Future<McpSession> opened() async {
    try {
      await begin();
      return this;
    } on Object {
      try {
        await close();
      } on Object catch (e) {
        logFailure(
          "mcp",
          "closing the session after a failed handshake failed",
          e,
        );
      }
      rethrow;
    }
  }

  @protected
  int nextId() => _nextId++;

  @protected
  bool get closed => _closed;

  /// [params] as this version sends them.
  @protected
  Json paramsFor(Json params, {required bool asks}) => params;

  @override
  Future<List<McpToolInfo>> tools() => _list(McpList.tools, () async {
    final (tools, ttl) = await _all("tools/list", "tools", _toolOf);
    return ([...tools.nonNulls], ttl);
  });

  /// The tool in [json], or null for one Entoli cannot call.
  static McpToolInfo? _toolOf(Json json) {
    try {
      return McpToolInfo.fromJson(json);
    } on McpInvalidTool catch (e) {
      logFailure("mcp", "$e");
      return null;
    }
  }

  @override
  Future<List<McpPromptInfo>> prompts() => _list(
    McpList.prompts,
    () => _all("prompts/list", "prompts", McpPromptInfo.fromJson),
  );

  @override
  Future<List<McpResourceInfo>> resources() => _list(
    McpList.resources,
    () => _all("resources/list", "resources", McpResourceInfo.fromJson),
  );

  /// Not kept: templates change with the resources, and are read rarely.
  @override
  Future<List<McpResourceTemplate>> resourceTemplates() async => (await _all(
    "resources/templates/list",
    "resourceTemplates",
    McpResourceTemplate.fromJson,
  )).$1;

  @override
  Future<McpToolResult> callTool(
    McpToolInfo tool,
    Json arguments, {
    McpAsker? asker,
    Future<void>? cancel,
  }) async => McpToolResult.fromJson(
    await request(
      "tools/call",
      {"name": tool.name, "arguments": arguments},
      name: tool.name,
      paramHeaders: {
        for (final param in tool.headerParams)
          if (param.valueIn(arguments) case final Object value)
            param.header: value,
      },
      asker: asker,
      cancel: cancel,
      timeout: callTimeout,
    ),
  );

  @override
  Future<McpPromptResult> prompt(
    String name,
    Map<String, String> arguments, {
    McpAsker? asker,
  }) async => McpPromptResult.fromJson(
    await request(
      "prompts/get",
      {"name": name, "arguments": arguments},
      name: name,
      asker: asker,
    ),
  );

  @override
  Future<List<McpResourceContents>> read(
    String uri, {
    McpAsker? asker,
    Future<void>? cancel,
  }) async => itemsOf(
    await request(
      "resources/read",
      {"uri": uri},
      name: uri,
      asker: asker,
      cancel: cancel,
    ),
    "contents",
    McpResourceContents.fromJson,
  );

  @override
  Stream<McpList> get changes => _changes.stream;

  @override
  Future<void> close() async {
    _closed = true;
    try {
      await listening?.cancel();
      await _changes.close();
    } finally {
      await transport.close();
    }
  }

  /// Tells the server [method] happened, and waits for the transport to take
  /// it.
  @protected
  Future<void> notify(String method, [Json params = const {}]) async {
    if (_closed) throw const McpConnectionError("The connection is closed.");
    try {
      await transport
          .send(
            McpOutgoing(
              method: method,
              params: paramsFor(params, asks: false),
              framing: framing,
            ),
          )
          .drain<void>()
          .timeout(listTimeout);
    } on TimeoutException {
      throw McpConnectionError(
        "The server did not take $method in ${listTimeout.inSeconds}s.",
      );
    }
  }

  /// [kind]'s list: the copy kept, while it is fresh, or [fetch]'s.
  Future<List<T>> _list<T extends Object>(
    McpList kind,
    Future<(List<T>, Duration)> Function() fetch,
  ) async {
    if (_lists[kind] case final kept? when kept.fresh) {
      return kept.value as List<T>;
    }
    final generation = _generation;
    final (items, ttl) = await fetch();
    if (ttl > Duration.zero && generation == _generation) {
      _lists[kind] = _Fresh(items, ttl);
    }
    return items;
  }

  /// Every item of a paginated list, and how long the server says it stays
  /// fresh: the shortest of its pages'.
  Future<(List<T>, Duration)> _all<T>(
    String method,
    String key,
    T Function(Json) read,
  ) async {
    final items = <T>[];
    final ttl = await _pages(
      method,
      (page) => items.addAll(itemsOf(page, key, read)),
    );
    return (items, ttl);
  }

  Future<Duration> _pages(String method, void Function(Json page) take) async {
    String? cursor;
    var ttl = const Duration(days: 1);
    for (var page = 0; page < _maxPages; page++) {
      final result = await request(method, {"cursor": ?cursor});
      take(result);
      final pageMs = jsonAs<int>(result["ttlMs"]) ?? 0;
      final pageTtl = Duration(milliseconds: pageMs < 0 ? 0 : pageMs);
      if (pageTtl < ttl) ttl = pageTtl;
      cursor = result["nextCursor"] as String?;
      if (cursor == null) return ttl;
    }
    throw McpConnectionError("$method never reached its last page.");
  }

  /// [method]'s result, sent again with the answers the server asks for
  /// until it is complete.
  @protected
  Future<Json> request(
    String method,
    Json params, {
    String? name,
    Map<String, Object> paramHeaders = const {},
    McpAsker? asker,
    Future<void>? cancel,
    Duration timeout = listTimeout,
  }) async {
    var round = params;
    for (var i = 0; i < _maxRounds; i++) {
      final result = await _send(
        McpOutgoing(
          id: nextId(),
          method: method,
          params: paramsFor(round, asks: asker != null),
          framing: framing,
          name: name,
          paramHeaders: paramHeaders,
        ),
        cancel: cancel,
        timeout: timeout,
      );
      switch (result["resultType"]) {
        case null || "complete":
          return result;
        case "input_required":
          round = {
            ...params,
            "inputResponses": await _answer(result["inputRequests"], asker),
            if (result["requestState"] case final String state)
              "requestState": state,
          };
        case final other:
          throw McpConnectionError("The server answered with a $other result.");
      }
    }
    throw McpConnectionError("The server kept asking for more input.");
  }

  /// The answers to what the server asked for, by its keys.
  Future<Json> _answer(Object? requests, McpAsker? asker) async {
    if (requests is! Map) return {};
    return {
      for (final MapEntry(:key, :value) in requests.entries)
        "$key": await _answerOne(value, asker),
    };
  }

  Future<Json> _answerOne(Object? request, McpAsker? asker) async {
    final ask = jsonObject(request);
    final params = jsonObject(ask["params"]);
    final elicitation = ask["method"] == "elicitation/create"
        ? McpElicitation.fromJson(params)
        : null;
    if (asker == null || elicitation == null) {
      throw McpConnectionError(
        "The server asked for ${ask["method"]}, which Entoli did not offer.",
      );
    }
    return (await asker.elicit(elicitation)).toJson();
  }

  /// The response to [message], its result or its error raised.
  Future<Json> _send(
    McpOutgoing message, {
    Future<void>? cancel,
    required Duration timeout,
  }) async {
    if (_closed) throw const McpConnectionError("The connection is closed.");
    final done = Completer<Json>();
    late final StreamSubscription<Json> subscription;
    subscription = transport
        .send(message)
        .listen(
          (incoming) {
            if (incoming["id"] != message.id || done.isCompleted) return;
            if (incoming["error"] case final Map error) {
              done.completeError(McpRpcError.fromJson(error.cast()));
            } else if (incoming["result"] case final Map result) {
              done.complete(result.cast());
            }
          },
          onError: (Object error) {
            if (!done.isCompleted) done.completeError(error);
          },
          onDone: () {
            if (!done.isCompleted) {
              done.completeError(
                McpConnectionError(
                  "The server ended ${message.method} unanswered.",
                ),
              );
            }
          },
        );
    void stop() {
      if (done.isCompleted) return;
      done.completeError(const McpRequestCancelled());
      subscription.cancel().ignore();
    }

    cancel?.then((_) => stop(), onError: (Object _) => stop());
    try {
      return await done.future.timeout(timeout);
    } on TimeoutException {
      throw McpConnectionError(
        "The server did not answer ${message.method} in ${timeout.inSeconds}s.",
      );
    } finally {
      subscription.cancel().ignore();
    }
  }

  /// Drops the copy of [list] and tells whoever listens that it changed.
  @protected
  void listChanged(McpList list) {
    _generation++;
    _lists.remove(list);
    if (!_changes.isClosed) _changes.add(list);
  }
}

/// A list kept for as long as the server said it stays fresh.
class _Fresh<T> {
  _Fresh(this.value, Duration ttl) : _until = DateTime.now().add(ttl);

  final T value;
  final DateTime _until;

  bool get fresh => DateTime.now().isBefore(_until);
}
