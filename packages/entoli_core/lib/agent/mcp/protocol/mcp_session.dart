import "mcp_elicitation.dart";
import "mcp_errors.dart";
import "mcp_transport.dart";
import "mcp_types.dart";

export "mcp_elicitation.dart";
export "mcp_errors.dart";
export "mcp_transport.dart";
export "mcp_types.dart";

/// Who answers when a server asks for input in the middle of a request: the
/// user, where the turn has someone to ask. A request made without one tells
/// the server there is nobody, so it never asks.
abstract interface class McpAsker {
  Future<McpElicitAnswer> elicit(McpElicitation request);
}

/// One of a server's lists, which the server says has changed.
enum McpList { tools, prompts, resources }

/// What Entoli says of itself to a server.
class McpClientInfo {
  const McpClientInfo({required this.name, required this.version});

  final String name;
  final String version;

  Json toJson() => {"name": name, "version": version};
}

/// A server as one protocol version speaks to it: what the rest of the app
/// asks of a server, whichever version answers. Each version is an
/// [McpProtocol], and `Mcp2026Session` and `Mcp2025Session` are the ones this
/// build speaks.
abstract interface class McpSession {
  /// The protocol version it speaks.
  String get version;

  McpDiscovery get discovery;

  /// Each list, read whole. A copy is kept for as long as the server says it
  /// stays fresh, or until it says the list changed.
  Future<List<McpToolInfo>> tools();
  Future<List<McpPromptInfo>> prompts();
  Future<List<McpResourceInfo>> resources();
  Future<List<McpResourceTemplate>> resourceTemplates();

  /// Calls [tool] with [arguments], stopping where [cancel] completes first.
  Future<McpToolResult> callTool(
    McpToolInfo tool,
    Json arguments, {
    McpAsker? asker,
    Future<void>? cancel,
  });

  Future<McpPromptResult> prompt(
    String name,
    Map<String, String> arguments, {
    McpAsker? asker,
  });

  Future<List<McpResourceContents>> read(
    String uri, {
    McpAsker? asker,
    Future<void>? cancel,
  });

  /// Each list the server says has changed, as it says it.
  Stream<McpList> get changes;

  /// Whether [changes] hears of the tools.
  bool get saysToolsChange;

  /// Ends the session and its transport.
  Future<void> close();
}

/// A version of the protocol: how a session over a transport is begun.
abstract interface class McpProtocol {
  String get version;

  /// Whether its handshake commits a program to it, so nothing else may be
  /// sent until it is answered, nor another version spoken after.
  bool get opensAlone;

  /// What a handshake in this version that failed with [failure] says of it.
  McpVerdict verdictOn(McpException failure);

  /// A session with the server [transport] reaches, after asking it what it
  /// offers. Where the server will not speak it, fails with an `McpException`
  /// and leaves [transport] open, for another version to be tried on. Stops
  /// asking where [cancel] completes first.
  Future<McpSession> connect(
    McpTransport transport,
    McpClientInfo client, {
    Future<void>? cancel,
  });
}
