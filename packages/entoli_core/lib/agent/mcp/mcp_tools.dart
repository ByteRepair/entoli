import "dart:async";
import "dart:convert";

import "package:crypto/crypto.dart";

import "../../model/agent_backend.dart" show AgentEvent;
import "../../model/formatting.dart" show safeCut;
import "../connectors/connector.dart";
import "../connectors/connector_tool.dart";
import "../tools/turn.dart";
import "mcp_asker.dart";
import "mcp_connection.dart";
import "protocol/mcp_session.dart";

/// What every tool of [server] is named after: `mcp__<server>__`.
String mcpToolPrefix(String server) => "mcp__${server.replaceAll("-", "_")}__";

/// A provider's longest tool name.
const _nameLimit = 64;

/// [tool] of [server] as the model calls it: the server's prefix, then the
/// tool's name with anything a provider refuses made `_`. One too long for
/// a provider is cut, and ends in a hash of the whole so two cut alike
/// stay apart.
String mcpToolName(String server, String tool) {
  final whole =
      "${mcpToolPrefix(server)}"
      "${tool.replaceAll(RegExp("[^A-Za-z0-9_-]"), "_")}";
  if (whole.length <= _nameLimit) return whole;
  final hash = sha1.convert(utf8.encode(tool)).toString().substring(0, 6);
  return "${whole.substring(0, _nameLimit - 7)}_$hash";
}

/// A tool of an MCP server's, called on the server. Gated as a change
/// unless the server says it only reads, and what the server says of it
/// handed to the classifier as the server's claim rather than the truth.
abstract class McpServerTool extends ConnectorCallTool<Map<String, Object?>> {
  McpServerTool(super.offer, this.server);

  final McpConnector server;

  @override
  Connector get connector => server;

  @override
  bool get appWorded => false;

  /// Whether it changes nothing, by the server's word.
  bool get readOnly;

  @override
  bool get changes => !readOnly;

  @override
  bool get handed =>
      offered &&
      offer.agent.offersConnectorTool(server.kind.id, readOnly: readOnly);

  @override
  Map<String, Object?> parse(ToolArgs args) => args.all;

  @override
  Future<Object?> performIn(Turn turn, Map<String, Object?> request) =>
      _call(turn, request, null);

  @override
  Future<Object?> performShowing(
    Turn turn,
    Map<String, Object?> request,
    void Function(AgentEvent event) show,
  ) => _call(
    turn,
    request,
    server.attended
        ? TurnMcpAsker(
            server: server.name,
            turn: turn,
            show: show,
            launcher: server.launcher,
            callId:
                "${server.name}.$name.${DateTime.now().microsecondsSinceEpoch}",
          )
        : null,
  );

  /// The call on the server, given up on where the turn is stopped first.
  Future<Object?> _call(
    Turn turn,
    Map<String, Object?> request,
    McpAsker? asker,
  ) async {
    final stop = Completer<void>();
    final call = server.connection.use(
      (session) => callOn(session, request, asker, stop.future),
    );
    final answered = await turn.untilStopped(call);
    if (answered == null) {
      stop.complete();
      unawaited(call.then((_) {}, onError: (_) {}));
      throw const McpRequestCancelled();
    }
    return answered;
  }

  /// The request itself, and its answer as the model reads it.
  Future<Object?> callOn(
    McpSession session,
    Map<String, Object?> request,
    McpAsker? asker,
    Future<void> cancel,
  );
}

/// One of the tools a server lists.
class McpTool extends McpServerTool {
  McpTool(super.offer, super.server, this.info);

  final McpToolInfo info;

  @override
  String get name => mcpToolName(server.name, info.name);

  @override
  String get description => info.description ?? info.shownName;

  @override
  Map<String, dynamic> get schema => info.inputSchema;

  @override
  bool get readOnly => info.hints.readOnly;

  @override
  String get failure => "${server.name}'s ${info.name} failed";

  @override
  Future<String?> describe(Map<String, Object?> request) async =>
      "${server.name}: ${info.shownName}";

  @override
  Map<String, Object?> judgedBeside(String? described) => {
    "untrusted_server": server.name,
    "untrusted_tool": info.name,
    if (info.description case final text?)
      "untrusted_description": safeCut(text, 300),
    "untrusted_annotations": info.hints.toJson(),
  };

  @override
  Future<Object?> callOn(
    McpSession session,
    Map<String, Object?> request,
    McpAsker? asker,
    Future<void> cancel,
  ) async {
    final result = await session.callTool(
      info,
      request,
      asker: asker,
      cancel: cancel,
    );
    final text = [
      for (final block in result.content) block.asText,
      if (result.content.isEmpty && result.structured != null)
        jsonEncode(result.structured),
    ].join("\n\n");
    return ToolAnswer.quoting(text, failed: result.isError);
  }
}

/// The resources a server offers to be read, and the templates that name
/// more of them.
class McpListResourcesTool extends McpServerTool {
  McpListResourcesTool(super.offer, super.server);

  @override
  String get name => mcpToolName(server.name, "list_resources");

  @override
  String get description =>
      "List the resources the MCP server ${server.name} offers to be read: "
      "each one's URI, name and type, and the URI templates that name more.";

  @override
  Map<String, dynamic> get schema => const {
    "type": "object",
    "properties": <String, Object?>{},
  };

  @override
  bool get readOnly => true;

  @override
  String get failure => "Listing ${server.name}'s resources failed";

  @override
  Future<Object?> callOn(
    McpSession session,
    Map<String, Object?> request,
    McpAsker? asker,
    Future<void> cancel,
  ) async {
    final (resources, templates) = await (
      session.resources(),
      session.resourceTemplates().catchError(
        (_) => const <McpResourceTemplate>[],
        test: (e) => e is McpRpcError,
      ),
    ).wait;
    return ToolAnswer({
      "resources": [for (final resource in resources) resource.toJson()],
      if (templates.isNotEmpty)
        "templates": [for (final template in templates) template.toJson()],
    });
  }
}

/// One resource of a server's, read by its URI.
class McpReadResourceTool extends McpServerTool {
  McpReadResourceTool(super.offer, super.server);

  @override
  String get name => mcpToolName(server.name, "read_resource");

  @override
  String get description =>
      "Read a resource of the MCP server ${server.name} by its URI, as "
      "${mcpToolName(server.name, "list_resources")} lists them or a "
      "template names them.";

  @override
  Map<String, dynamic> get schema => const {
    "type": "object",
    "properties": {
      "uri": {"type": "string", "description": "The resource's URI."},
    },
    "required": ["uri"],
  };

  @override
  bool get readOnly => true;

  @override
  String get failure => "Reading the resource failed";

  @override
  Map<String, Object?> parse(ToolArgs args) {
    final uri = args.string("uri");
    if (uri == null) throw const ToolArgError("Name the resource's uri.");
    return {"uri": uri};
  }

  @override
  Future<String?> describe(Map<String, Object?> request) async =>
      "${server.name}: ${request["uri"]}";

  @override
  Future<Object?> callOn(
    McpSession session,
    Map<String, Object?> request,
    McpAsker? asker,
    Future<void> cancel,
  ) async {
    final contents = await session.read(
      request["uri"] as String,
      asker: asker,
      cancel: cancel,
    );
    return ToolAnswer.quoting(
      [for (final part in contents) part.asText].join("\n\n"),
    );
  }
}
