import "dart:convert";

import "package:file/local.dart";
import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/agent/builtin_agent.dart";
import "package:entoli_core/agent/builtin_options.dart";
import "package:entoli_core/agent/llm/llm_client.dart";
import "package:entoli_core/agent/tools/mcp_customization_tools.dart";
import "package:entoli_core/agent/tools/skill_tool.dart";
import "package:entoli_core/model/agent_backend.dart";
import "package:entoli_core/model/cards/mcp_setup.dart";
import "package:entoli_core/model/mcp_server_config.dart";
import "package:entoli_core/model/mcp_server_editor.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/permission.dart";
import "package:entoli_core/model/prompt_library.dart";

import "../../../fakes.dart";
import "../builtin_fakes.dart";

void main() {
  late _Editor editor;

  setUp(() => editor = _Editor());

  /// The skill loaded, then [name] called with [args]: what the call came
  /// to, and the tools the second step was offered.
  Future<({ToolResult result, List<String> offered})> call(
    String name,
    Map<String, Object?> args, {
    ApproveMode mode = ApproveMode.never,
    ApprovalResponse approval = ApprovalResponse.allow,
    bool editing = true,
  }) async {
    LlmCompletion calling(String name, Map<String, Object?> args) =>
        LlmCompletion(
          message: LlmMessage(
            role: LlmRole.assistant,
            toolCalls: [
              LlmToolCall(
                id: name,
                name: name,
                argumentsJson: jsonEncode(args),
              ),
            ],
          ),
        );
    final client = FakeLlmClient([
      [
        calling(skillToolName, {"skill": const McpCustomizationScope().skill}),
      ],
      [calling(name, args)],
      [saidOnly("done")],
    ]);
    final events = await BuiltinAgent(
      fs: const LocalFileSystem(),
      session: BuiltinSession(),
      client: client,
      shell: FakeShell((_) => ok(""), canRunCommands: true),
      workspace: "/tmp/workspace",
      projectWorkspace: "/tmp/project",
      model: "fake-model",
      options: const BuiltinOptions(),
      approveMode: mode,
      approve: (_) async => approval,
      answer: (request) async => request.unanswered,
      library: PromptLibrary([
        PromptDocument(
          kind: CompletionKind.skill,
          name: const McpCustomizationScope().skill,
          frontmatter: const {"description": "d"},
          body: "b",
        ),
      ]),
      editMcp: editing ? editor : null,
    ).run(userMessage("add it")).toList();
    return (
      result: events
          .whereType<ToolResultEvent>()
          .map((e) => e.result)
          .lastWhere((r) => r.callId == name),
      offered: [for (final tool in client.calls[1].tools) tool.name],
    );
  }

  test("a server that needs a header is added with none, and the card asks "
      "for it", () async {
    final (:result, :offered) = await call(mcpAddName, {
      "name": "github",
      "url": "https://api.example.com/mcp",
      "headers": ["Authorization"],
      "level": "project",
    });

    expect(offered, containsAll([mcpListName, mcpAddName, mcpDeleteName]));
    final (:server, :level, :on) = editor.entries.single;
    expect((server.name, level, on), ("github", McpLevel.project, true));
    expect((server as RemoteMcpServer).headers, ["Authorization"]);
    final setup = McpSetup.from(result.card!)!;
    expect(setup.server, server.id);
    expect(setup.fields, ["Authorization"]);
    expect(result.output, contains("the turn has ended"));
  });

  test("a server that answers shows no card", () async {
    final (:result, offered: _) = await call(mcpAddName, {
      "name": "docs",
      "url": "https://docs.example.com/mcp",
    });

    expect(result.card, isNull);
    expect(result.output, contains("lists 3 tools"));
  });

  test("a server that wants a sign-in gets a card offering it", () async {
    editor.reached = const McpWantsSignIn();

    final (:result, offered: _) = await call(mcpAddName, {
      "name": "notion",
      "url": "https://mcp.example.com/mcp",
    });

    final setup = McpSetup.from(result.card!)!;
    expect(setup.fields, isEmpty);
    expect(setup.signIn, isTrue);
    expect(setup.url, Uri.parse("https://mcp.example.com/mcp"));
  });

  test("a local server is refused where the device runs none", () async {
    editor.runsLocal = false;

    final (:result, offered: _) = await call(mcpAddName, {
      "name": "files",
      "command": "npx",
    });

    expect(result.returnCode, isNot(0));
    expect(editor.entries, isEmpty);
  });

  test("a name taken at that level is refused", () async {
    editor.entries.add((
      server: RemoteMcpServer(
        id: "a",
        name: "docs",
        url: Uri.parse("https://a.example.com"),
      ),
      level: McpLevel.app,
      on: true,
    ));

    final (:result, offered: _) = await call(mcpAddName, {
      "name": "docs",
      "url": "https://b.example.com",
    });

    expect(result.returnCode, isNot(0));
    expect(editor.entries, hasLength(1));
  });

  test("an add the user denies changes nothing", () async {
    final (:result, offered: _) = await call(
      mcpAddName,
      {"name": "docs", "url": "https://docs.example.com/mcp"},
      mode: ApproveMode.ask,
      approval: ApprovalResponse.deny,
    );

    expect(result.returnCode, isNot(0));
    expect(editor.entries, isEmpty);
  });

  test("the list names what each server still needs, never a value", () async {
    editor.entries.add((
      server: const LocalMcpServer(
        id: "a",
        name: "db",
        command: "db-mcp",
        variables: ["DB_URL", "DB_KEY"],
      ),
      level: McpLevel.project,
      on: false,
    ));
    editor.set.add("DB_URL");

    final (:result, offered: _) = await call(mcpListName, {});

    expect(result.output, "- db (project, local db-mcp), off, needs DB_KEY");
  });

  test("delete removes the one named, and asks for the level where both "
      "have it", () async {
    McpServerEntry at(McpLevel level) => (
      server: RemoteMcpServer(
        id: level.name,
        name: "docs",
        url: Uri.parse("https://a.example.com"),
      ),
      level: level,
      on: true,
    );
    editor.entries.addAll([at(McpLevel.app), at(McpLevel.project)]);

    final both = await call(mcpDeleteName, {"name": "docs"});
    final one = await call(mcpDeleteName, {"name": "docs", "level": "app"});

    expect(both.result.returnCode, isNot(0));
    expect(one.result.returnCode, 0);
    expect([for (final e in editor.entries) e.level], [McpLevel.project]);
  });

  test("not offered to a turn with no editor", () async {
    final (result: _, :offered) = await call(mcpListName, {}, editing: false);

    expect(offered, isNot(contains(mcpListName)));
  });
}

/// The servers in memory, with the names in [set] holding a value.
class _Editor implements McpServerEditor {
  final entries = <McpServerEntry>[];
  final set = <String>{};
  McpReach reached = const McpReached(3);

  @override
  bool runsLocal = true;

  @override
  bool nameFree(String name, McpLevel level, String? project) =>
      !entries.any((e) => e.level == level && e.server.name == name);

  @override
  List<McpServerEntry> serversOf(String? project) => entries;

  @override
  Future<void> add(
    McpServerConfig server,
    McpLevel level,
    String? project,
  ) async => entries.add((server: server, level: level, on: server.enabled));

  @override
  Future<void> remove(
    McpServerConfig server,
    McpLevel level,
    String? project,
  ) async =>
      entries.removeWhere((e) => e.server.id == server.id && e.level == level);

  @override
  List<String> unset(McpServerConfig server) => [
    for (final name in server.secretNames)
      if (!set.contains(name)) name,
  ];

  @override
  Future<McpReach> reach(McpServerConfig server) async => reached;
}
