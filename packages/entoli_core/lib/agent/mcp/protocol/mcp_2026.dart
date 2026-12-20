import "dart:async";

import "../../../model/log.dart" show logFailure;
import "mcp_session.dart";
import "mcp_session_base.dart";

const _version = "2026-07-28";

/// MCP 2026-07-28: stateless, every request carrying who is asking and what
/// it can answer in its `_meta`, and a server that wants input mid-request
/// answering with what it needs rather than asking on its own.
class Mcp2026Protocol implements McpProtocol {
  const Mcp2026Protocol();

  @override
  String get version => _version;

  @override
  bool get opensAlone => false;

  @override
  Future<McpSession> connect(
    McpTransport transport,
    McpClientInfo client, {
    Future<void>? cancel,
  }) => Mcp2026Session._(transport, client).opened(cancel: cancel);
}

class Mcp2026Session extends McpSessionBase {
  Mcp2026Session._(super.transport, super.client);

  @override
  McpFraming get framing =>
      const McpFraming(version: _version, mirrorsRequest: true);

  /// The change subscription, and the wait before it is opened again.
  StreamSubscription<Json>? _listening;
  Timer? _retry;

  /// How many times a request is sent again with what the server asked for,
  /// before it is given up on as a loop.
  static const _maxRounds = 8;

  @override
  bool get saysToolsChange => discovery.capabilities.toolsChange;

  @override
  Future<void> begin({Future<void>? cancel}) async {
    final result = await _discover(cancel);
    final versions = [
      if (result["supportedVersions"] case final List all)
        for (final v in all) "$v",
    ];
    if (!versions.contains(version)) {
      throw McpNoSharedVersion(versions, asked: [version]);
    }
    final meta = jsonObject(result["_meta"]);
    discovered(
      result,
      versions: versions,
      server: meta["io.modelcontextprotocol/serverInfo"],
    );
  }

  /// The answer to `server/discover`. An error only this era's servers give
  /// is the server's own failure, not a sign of an older one.
  Future<Json> _discover(Future<void>? cancel) async {
    try {
      return await handshake("server/discover", {}, cancel: cancel);
    } on McpUnsupportedVersion catch (e) {
      throw McpNoSharedVersion(e.supported, asked: [version]);
    } on McpRpcError catch (e) {
      if (e.code != McpRpcError.headerMismatch) rethrow;
      throw McpConnectionError(e.message);
    }
  }

  @override
  void changesWanted() {
    if (_listening == null && discovery.capabilities.saysChanges) _listen();
  }

  @override
  Future<void> close() async {
    _retry?.cancel();
    try {
      await _listening?.cancel();
    } finally {
      await super.close();
    }
  }

  /// [params] as this version sends them: with who is asking and what it
  /// can answer.
  @override
  Json paramsFor(Json params, {required bool asks}) => {
    ...params,
    "_meta": {
      "io.modelcontextprotocol/protocolVersion": version,
      "io.modelcontextprotocol/clientInfo": clientJson,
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
  @override
  Future<Json> request(
    String method,
    Json params, {
    String? name,
    Map<String, Object> paramHeaders = const {},
    McpAsker? asker,
    Future<void>? cancel,
    Duration timeout = McpSessionBase.listTimeout,
  }) async {
    var round = params;
    for (var i = 0; i < _maxRounds; i++) {
      final result = await super.request(
        method,
        round,
        name: name,
        paramHeaders: paramHeaders,
        asker: asker,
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

  /// Hears which lists change, for as long as the session is open: each says
  /// so and the copy of it is dropped. A stream that ends is opened again,
  /// waiting longer each time it fails.
  void _listen({Duration wait = Duration.zero}) {
    if (closed) return;
    final capabilities = discovery.capabilities;
    final id = nextId();
    _listening = transport
        .send(
          McpOutgoing(
            id: id,
            method: "subscriptions/listen",
            params: paramsFor({
              "notifications": {
                if (capabilities.toolsChange) "toolsListChanged": true,
                if (capabilities.promptsChange) "promptsListChanged": true,
                if (capabilities.resourcesChange) "resourcesListChanged": true,
              },
            }, asks: false),
            framing: framing,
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
            listChanged(changed);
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
    if (closed) return;
    final next = waited == Duration.zero
        ? const Duration(seconds: 2)
        : waited * 2 > const Duration(minutes: 5)
        ? const Duration(minutes: 5)
        : waited * 2;
    _retry = Timer(next, () => _listen(wait: next));
  }
}
