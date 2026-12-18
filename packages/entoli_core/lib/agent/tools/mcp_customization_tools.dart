import "../../model/agent_backend.dart";
import "../../model/cards/mcp_setup.dart";
import "../../model/mcp_server_config.dart";
import "../../model/mcp_server_editor.dart";
import "../../model/models.dart";
import "../../model/shell.dart";
import "../../model/tool_arg.dart";
import "../approval_gate.dart";
import "../llm/llm_client.dart";
import "../mcp/mcp_server.dart" show McpServerKind;
import "agent_tool.dart";
import "turn.dart";

/// The tools that add, list and remove the user's MCP servers.
class McpCustomizationScope extends ToolScope {
  const McpCustomizationScope();

  @override
  String get skill => "mcp-customization";

  @override
  List<AgentTool> tools(ToolOffer offer) => [
    McpListTool(offer),
    McpAddTool(offer),
    McpDeleteTool(offer),
  ];
}

const mcpListName = "mcp_list";
const mcpAddName = "mcp_add";
const mcpDeleteName = "mcp_delete";

abstract class _McpTool extends AgentTool {
  _McpTool(super.offer);

  @override
  ToolGroup get group => ToolGroup.settings;

  @override
  bool get offered => offer.editsMcp;

  static const levelSchema = {
    "type": "string",
    "enum": ["app", "project"],
    "description":
        "`app` for every project, `project` for this chat's project alone.",
  };

  /// [call]'s gated [change], as its result: what it said, or the refusal.
  Stream<AgentEvent> gated(
    LlmToolCall call,
    Turn turn,
    String text,
    Future<String> Function() change, {
    ToolCard? Function()? card,
  }) async* {
    yield toolCalled(call, text);
    final outcome = GateOutcome();
    yield* turn.gate.decide(
      call,
      name,
      () async {
        try {
          return ShellResult(returnCode: 0, output: await change());
        } on StateError catch (e) {
          return ShellResult.failed(e.message);
        }
      },
      outcome,
      argumentsText: text,
    );
    final result = outcome.resultOf(call);
    final shown = result.returnCode == 0 ? card?.call() : null;
    yield ToolResultEvent(
      shown == null ? result : result.copyWith(card: shown),
    );
    if (shown != null) turn.endTurn();
  }
}

/// The servers a chat in this project has.
class McpListTool extends _McpTool {
  McpListTool(super.offer);

  @override
  String get name => mcpListName;

  @override
  String get description =>
      "List the user's MCP servers this chat's project has: name, level, "
      "where it is, whether it is on, and which values it still needs.";

  @override
  Map<String, dynamic> get schema => {"type": "object", "properties": {}};

  @override
  Stream<AgentEvent> run(LlmToolCall call, Turn turn) async* {
    yield toolCalled(call);
    final editor = turn.editMcp!;
    final servers = editor.serversOf(turn.project);
    yield toolOk(
      call,
      servers.isEmpty
          ? "No MCP servers."
          : [
              for (final (:server, :level, :on) in servers)
                _line(server, level, on, editor.unset(server)),
            ].join("\n"),
    );
  }

  static String _line(
    McpServerConfig server,
    McpLevel level,
    bool on,
    List<String> unset,
  ) => [
    "- ${server.name} (${level.name}, ${_kind(server)} ${server.where})",
    on ? "on" : "off",
    if (unset.isNotEmpty) "needs ${unset.join(", ")}",
  ].join(", ");
}

String _kind(McpServerConfig server) => switch (server) {
  RemoteMcpServer() => "remote",
  LocalMcpServer() => "local",
};

/// Add a server, and show the user a card for the values it needs.
class McpAddTool extends _McpTool {
  McpAddTool(super.offer);

  @override
  String get name => mcpAddName;

  @override
  String get description =>
      "Add an MCP server: a remote one by `url`, or a local program by "
      "`command`. Never pass a secret's value: name the headers or "
      "variables it needs and the user types the values into a card.";

  @override
  Map<String, dynamic> get schema => {
    "type": "object",
    "properties": {
      "name": {
        "type": "string",
        "description":
            "Lowercase letters, digits and dashes, starting with a letter; "
            "at most 24 characters.",
      },
      "url": {"type": "string", "description": "A remote server's address."},
      "headers": {
        "type": "array",
        "items": {"type": "string"},
        "description": "Names of the headers a remote server needs.",
      },
      "client_id": {
        "type": "string",
        "description":
            "A client id the user registered with the server's sign-in, "
            "only where its instructions say to.",
      },
      "command": {"type": "string", "description": "A local server's program."},
      "args": {
        "type": "array",
        "items": {"type": "string"},
      },
      "variables": {
        "type": "array",
        "items": {"type": "string"},
        "description": "Names of the environment variables it needs.",
      },
      "level": _McpTool.levelSchema,
      "note": {
        "type": "string",
        "description": "What the user wants it for, in a line.",
      },
    },
    "required": ["name"],
  };

  @override
  Stream<AgentEvent> run(LlmToolCall call, Turn turn) async* {
    final editor = turn.editMcp!;
    final args = decodeArgs(call.argumentsJson) ?? const {};
    final level = McpLevel.named(args["level"] as String?) ?? McpLevel.app;
    final parsed = _server(args, editor);
    if (parsed is String) {
      yield* toolRejected(call, parsed);
      return;
    }
    final server = parsed as McpServerConfig;
    final taken = editor
        .serversOf(turn.project)
        .any((e) => e.level == level && e.server.name == server.name);
    if (taken) {
      yield* toolRejected(
        call,
        "A server named ${server.name} is already at the ${level.name} "
        "level; pick another name or remove it first.",
      );
      return;
    }
    yield* _add(call, turn, editor, server, level);
  }

  Stream<AgentEvent> _add(
    LlmToolCall call,
    Turn turn,
    McpServerEditor editor,
    McpServerConfig server,
    McpLevel level,
  ) {
    McpSetup? setup;
    final text = switch (server) {
      RemoteMcpServer(:final url) => "${server.name}: $url",
      LocalMcpServer(:final command, :final arguments) =>
        "${server.name}: ${[command, ...arguments].join(" ")}",
    };
    return gated(call, turn, "$text (${level.name})", () async {
      await editor.add(server, level, turn.project);
      final unset = editor.unset(server);
      final reach = unset.isEmpty ? await editor.reach(server) : null;
      final signIn = reach is McpWantsSignIn;
      if (unset.isNotEmpty || signIn) {
        setup = McpSetup(
          server: server.id,
          name: server.name,
          fields: unset,
          url: server is RemoteMcpServer ? server.url : null,
          clientId: server is RemoteMcpServer ? server.clientId : null,
          signIn: signIn,
        );
        final asks = [
          if (unset.isNotEmpty) "fill in ${unset.join(", ")}",
          if (signIn) "sign in",
        ].join(" and ");
        return "Added ${server.name}. The user was shown a card to $asks; "
            "the turn has ended, and their next message says when it is "
            "done. Its tools are then behind the skill "
            "`${McpServerKind.skillOf(server.name)}`.";
      }
      return switch (reach) {
        McpReached(:final tools) =>
          "Added ${server.name}; it lists $tools tools, behind the skill "
              "`${McpServerKind.skillOf(server.name)}`.",
        McpUnreached(:final reason) =>
          "Added ${server.name}, but it did not answer: $reason",
        _ => "Added ${server.name}.",
      };
    }, card: () => setup?.card);
  }

  /// The server [args] describe, or why they describe none.
  static Object _server(Map<String, dynamic> args, McpServerEditor editor) {
    final name = args["name"];
    if (name is! String || !isMcpServerName(name)) {
      return "`name` takes lowercase letters, digits and dashes, starting "
          "with a letter, at most 24 characters.";
    }
    final url = args["url"], command = args["command"];
    final note = switch (args["note"]) {
      final String note when note.trim().isNotEmpty => note.trim(),
      _ => null,
    };
    List<String>? names(String key) => switch (args[key]) {
      null => const [],
      final List<dynamic> list when list.every(_isName) => list.cast(),
      _ => null,
    };
    switch ((url, command)) {
      case (final String url, null):
        final uri = Uri.tryParse(url);
        final headers = names("headers");
        if (uri == null || !const {"https", "http"}.contains(uri.scheme)) {
          return "`url` is an http or https address.";
        }
        if (headers == null) return "`headers` is a list of header names.";
        return RemoteMcpServer(
          id: McpServerConfig.newId(),
          name: name,
          url: uri,
          headers: headers,
          clientId: _string(args["client_id"]),
          note: note,
        );
      case (null, final String command) when command.trim().isNotEmpty:
        if (!editor.runsLocal) {
          return "This device runs no local servers; add a remote one.";
        }
        final arguments = args["args"];
        final variables = names("variables");
        if (arguments != null &&
            (arguments is! List || arguments.any((a) => a is! String))) {
          return "`args` is a list of strings.";
        }
        if (variables == null) return "`variables` is a list of names.";
        return LocalMcpServer(
          id: McpServerConfig.newId(),
          name: name,
          command: command.trim(),
          arguments: [...?(arguments as List?)?.cast<String>()],
          variables: variables,
          note: note,
        );
      default:
        return "Pass a remote server's `url` or a local server's `command`, "
            "not both.";
    }
  }

  static bool _isName(Object? name) =>
      name is String && RegExp(r"^[A-Za-z0-9_-]+$").hasMatch(name);

  static String? _string(Object? value) =>
      value is String && value.trim().isNotEmpty ? value.trim() : null;
}

/// Remove a server and everything kept for it.
class McpDeleteTool extends _McpTool {
  McpDeleteTool(super.offer);

  @override
  String get name => mcpDeleteName;

  @override
  String get description =>
      "Remove one of the user's MCP servers, with its secrets and sign-in.";

  @override
  Map<String, dynamic> get schema => {
    "type": "object",
    "properties": {
      "name": {"type": "string"},
      "level": _McpTool.levelSchema,
    },
    "required": ["name"],
  };

  @override
  Stream<AgentEvent> run(LlmToolCall call, Turn turn) async* {
    final editor = turn.editMcp!;
    final name = stringArg(call.argumentsJson, "name");
    final level = McpLevel.named(stringArg(call.argumentsJson, "level"));
    final found = [
      for (final entry in editor.serversOf(turn.project))
        if (entry.server.name == name &&
            (level == null || entry.level == level))
          entry,
    ];
    if (found.length != 1) {
      yield* toolRejected(
        call,
        found.isEmpty
            ? "No MCP server named $name; $mcpListName lists them."
            : "$name is at both levels; pass `level`.",
      );
      return;
    }
    final (:server, level: at, on: _) = found.single;
    yield* gated(call, turn, "${server.name} (${at.name})", () async {
      await editor.remove(server, at, turn.project);
      return "Removed ${server.name}.";
    });
  }
}
