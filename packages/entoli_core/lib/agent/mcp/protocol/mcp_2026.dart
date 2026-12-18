import "dart:async";

import "../../../model/log.dart" show logFailure;
import "mcp_session.dart";

/// MCP 2026-07-28: stateless, every request carrying who is asking and what
/// it can answer in its `_meta`, and a server that wants input mid-request
/// answering with what it needs rather than asking on its own.
class Mcp2026Protocol implements McpProtocol {
  const Mcp2026Protocol();

  @override
  String get version => "2026-07-28";

  @override
  Future<McpSession> connect(
    McpTransport transport,
    McpClientInfo client,
  ) async {
    final session = Mcp2026Session._(transport, client, version);
    await session._discover();
    return session;
  }
}

class Mcp2026Session implements McpSession {
  Mcp2026Session._(this._transport, this._client, this._version);

  final McpTransport _transport;
  final McpClientInfo _client;
  final String _version;

  var _nextId = 0;
  var _closed = false;

  @override
  late final McpDiscovery discovery;

  final _changes = StreamController<McpList>.broadcast();
  StreamSubscription<Json>? _listening;

  final _lists = <McpList, _Fresh<Object>>{};

  /// How long a request waits for its answer: a tool may take its time, a
  /// list should not.
  static const _callTimeout = Duration(minutes: 10);
  static const _listTimeout = Duration(seconds: 60);

  /// How many times a request is sent again with what the server asked for,
  /// before it is given up on as a loop.
  static const _maxRounds = 8;

  /// A list of more pages than this is a server that never ends one.
  static const _maxPages = 100;

  Future<void> _discover() async {
    final result = await _request("server/discover", {});
    final versions = [
      if (result["supportedVersions"] case final List all)
        for (final v in all) "$v",
    ];
    if (!versions.contains(_version)) throw McpUnsupportedVersion(versions);
    final meta = result["_meta"] is Map ? result["_meta"] as Map : const {};
    final server = meta["io.modelcontextprotocol/serverInfo"];
    discovery = McpDiscovery(
      versions: versions,
      capabilities: McpCapabilities.fromJson(
        result["capabilities"] is Map
            ? (result["capabilities"] as Map).cast<String, Object?>()
            : const {},
      ),
      server: server is Map
          ? McpServerInfo.fromJson(server.cast<String, Object?>())
          : null,
      instructions: result["instructions"] is String
          ? result["instructions"] as String
          : null,
    );
    if (discovery.capabilities.saysChanges) _listen();
  }

  @override
  Future<List<McpToolInfo>> tools() => _list(McpList.tools, () async {
    final tools = <McpToolInfo>[];
    final ttl = await _pages("tools/list", (page) {
      for (final json in itemsOf(page, "tools", (json) => json)) {
        try {
          tools.add(McpToolInfo.fromJson(json));
        } on McpInvalidTool catch (e) {
          logFailure("mcp", "$e");
        }
      }
    });
    return (tools, ttl);
  });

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
    await _request(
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
      timeout: _callTimeout,
    ),
  );

  @override
  Future<McpPromptResult> prompt(
    String name,
    Map<String, String> arguments, {
    McpAsker? asker,
  }) async => McpPromptResult.fromJson(
    await _request(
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
    await _request(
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
    await _listening?.cancel();
    await _changes.close();
    await _transport.close();
  }

  /// [kind]'s list: the copy kept, while it is fresh, or [fetch]'s.
  Future<List<T>> _list<T extends Object>(
    McpList kind,
    Future<(List<T>, Duration)> Function() fetch,
  ) async {
    if (_lists[kind] case final kept? when kept.fresh) {
      return kept.value as List<T>;
    }
    final (items, ttl) = await fetch();
    _lists[kind] = _Fresh(items, ttl);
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
      final result = await _request(method, {"cursor": ?cursor});
      take(result);
      final pageTtl = result["ttlMs"] is int ? result["ttlMs"] as int : 0;
      if (pageTtl < ttl.inMilliseconds) {
        ttl = Duration(milliseconds: pageTtl < 0 ? 0 : pageTtl);
      }
      cursor = result["nextCursor"] as String?;
      if (cursor == null) return ttl;
    }
    throw McpConnectionError("$method never reached its last page.");
  }

  /// [params] as this version sends them: with who is asking and what it
  /// can answer.
  Json _withMeta(Json params, {required bool asks}) => {
    ...params,
    "_meta": {
      "io.modelcontextprotocol/protocolVersion": _version,
      "io.modelcontextprotocol/clientInfo": _client.toJson(),
      "io.modelcontextprotocol/clientCapabilities": {
        if (asks)
          "elicitation": {
            "form": <String, Object?>{},
            "url": <String, Object?>{},
          },
      },
    },
  };

  /// [method]'s result, sent again with the answers the server asks for
  /// until it is complete.
  Future<Json> _request(
    String method,
    Json params, {
    String? name,
    Map<String, Object> paramHeaders = const {},
    McpAsker? asker,
    Future<void>? cancel,
    Duration timeout = _listTimeout,
  }) async {
    var round = params;
    for (var i = 0; i < _maxRounds; i++) {
      final result = await _send(
        McpOutgoing(
          id: _nextId++,
          method: method,
          params: _withMeta(round, asks: asker != null),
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
    final ask = request is Map
        ? request.cast<String, Object?>()
        : const <String, Object?>{};
    final params = ask["params"] is Map
        ? (ask["params"] as Map).cast<String, Object?>()
        : const <String, Object?>{};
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
    subscription = _transport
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
    cancel?.then((_) {
      if (done.isCompleted) return;
      done.completeError(const McpRequestCancelled());
      subscription.cancel();
    });
    try {
      return await done.future.timeout(timeout);
    } on TimeoutException {
      throw McpConnectionError(
        "The server did not answer ${message.method} in ${timeout.inSeconds}s.",
      );
    } finally {
      unawaited(subscription.cancel());
    }
  }

  /// Hears which lists change, for as long as the session is open: each says
  /// so and the copy of it is dropped. A stream that ends is opened again,
  /// waiting longer each time it fails.
  void _listen({Duration wait = Duration.zero}) {
    if (_closed) return;
    final capabilities = discovery.capabilities;
    final id = _nextId++;
    _listening = _transport
        .send(
          McpOutgoing(
            id: id,
            method: "subscriptions/listen",
            params: _withMeta({
              "notifications": {
                if (capabilities.toolsChange) "toolsListChanged": true,
                if (capabilities.promptsChange) "promptsListChanged": true,
                if (capabilities.resourcesChange) "resourcesListChanged": true,
              },
            }, asks: false),
          ),
        )
        .listen(
          (incoming) {
            final changed = switch (incoming["method"]) {
              "notifications/tools/list_changed" => McpList.tools,
              "notifications/prompts/list_changed" => McpList.prompts,
              "notifications/resources/list_changed" => McpList.resources,
              _ => null,
            };
            if (changed == null) return;
            _lists.remove(changed);
            if (!_changes.isClosed) _changes.add(changed);
            wait = Duration.zero;
          },
          onError: (Object error) {
            logFailure("mcp", "listening for changes failed", error);
            _again(wait);
          },
          onDone: () => _again(wait),
          cancelOnError: true,
        );
  }

  void _again(Duration waited) {
    if (_closed) return;
    final next = waited == Duration.zero
        ? const Duration(seconds: 2)
        : waited * 2 > const Duration(minutes: 5)
        ? const Duration(minutes: 5)
        : waited * 2;
    Timer(next, () => _listen(wait: next));
  }
}

/// A list kept for as long as the server said it stays fresh.
class _Fresh<T> {
  _Fresh(this.value, Duration ttl) : _until = DateTime.now().add(ttl);

  final T value;
  final DateTime _until;

  bool get fresh => DateTime.now().isBefore(_until);
}
