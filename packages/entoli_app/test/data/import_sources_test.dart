import "dart:convert";
import "dart:io";

import "package:archive/archive.dart" show ZstdEncoder;
import "package:file/local.dart";
import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;
import "package:sqlite3/sqlite3.dart" as sqlite;
import "package:entoli_core/model/chat_log.dart";
import "package:entoli_core/model/import/conversation_importer.dart";
import "package:entoli_core/model/import/import_context.dart";
import "package:entoli_core/model/import/import_ledger.dart";
import "package:entoli_core/model/import/import_targets.dart";
import "package:entoli_core/model/import/import_tool.dart";
import "package:entoli_core/model/import/import_types.dart";
import "package:entoli_core/model/import/prompt_importer.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/store/import/claude_import_source.dart";
import "package:entoli_core/store/import/codex_import_source.dart";

void main() {
  late Directory tmp;
  late String home;
  late String tempDir;
  const fs = LocalFileSystem();

  setUp(() {
    tmp = Directory.systemTemp.createTempSync("entoli-import-test");
    home = p.join(tmp.path, "home");
    tempDir = p.join(tmp.path, "tmp");
    Directory(home).createSync(recursive: true);
    Directory(tempDir).createSync(recursive: true);
  });

  tearDown(() {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  void write(String path, String content) {
    final file = File(path);
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(content);
  }

  ImportContext contextFor(_Targets targets, _Ledger ledger) => ImportContext(
    fs: fs,
    home: home,
    tempDir: tempDir,
    ledger: ledger,
    targets: targets,
    conversations: ConversationImporter(ledger: ledger, targets: targets),
    prompts: PromptImporter(targets),
    excludedRoots: [p.join(tmp.path, "entoli-data")],
    env: const {"CODEX_HOME": ""},
  );

  List<String> textsOf(List<ChatRecord> records) => [
    for (final record in records)
      if (record is PartRecord && record.part is TextPart)
        (record.part as TextPart).text,
  ];

  group("Claude", () {
    late String project;
    late _Targets targets;
    late _Ledger ledger;
    late ClaudeImportSource source;

    setUp(() {
      project = p.join(home, "proj");
      Directory(project).createSync(recursive: true);
      final encoded = "-${project.substring(1).replaceAll("/", "-")}";
      final log = [
        {"type": "summary", "summary": "Fix the bug"},
        {
          "type": "user",
          "uuid": "u1",
          "parentUuid": null,
          "cwd": project,
          "timestamp": "2026-01-01T10:00:00Z",
          "message": {"role": "user", "content": "Please fix the bug"},
        },
        {
          "type": "assistant",
          "uuid": "a1",
          "parentUuid": "u1",
          "cwd": project,
          "timestamp": "2026-01-01T10:00:05Z",
          "message": {
            "role": "assistant",
            "model": "claude-sonnet",
            "content": [
              {"type": "thinking", "thinking": "thinking hard"},
              {"type": "text", "text": "Sure"},
              {
                "type": "tool_use",
                "id": "t1",
                "name": "Bash",
                "input": {"command": "ls"},
              },
            ],
          },
        },
        {
          "type": "user",
          "uuid": "r1",
          "parentUuid": "a1",
          "cwd": project,
          "timestamp": "2026-01-01T10:00:06Z",
          "message": {
            "role": "user",
            "content": [
              {"type": "tool_result", "tool_use_id": "t1", "content": "ok"},
            ],
          },
        },
        {
          "type": "assistant",
          "uuid": "a2",
          "parentUuid": "r1",
          "cwd": project,
          "timestamp": "2026-01-01T10:00:07Z",
          "message": {
            "role": "assistant",
            "content": [
              {"type": "text", "text": "Done"},
            ],
          },
        },
        {
          "type": "assistant",
          "uuid": "side",
          "parentUuid": "a1",
          "isSidechain": true,
          "message": {
            "role": "assistant",
            "content": [
              {"type": "text", "text": "subagent words"},
            ],
          },
        },
      ];
      write(
        p.join(home, ".claude", "projects", encoded, "s1.jsonl"),
        log.map(jsonEncode).join("\n"),
      );
      write(p.join(home, ".claude", "CLAUDE.md"), "Global rules");
      write(p.join(project, "CLAUDE.md"), "Project rules");
      write(
        p.join(project, ".claude", "skills", "my-skill", "SKILL.md"),
        "---\nname: my-skill\ndescription: Does things\nargument-hint: x\n---\n"
        "Body of the skill.\n",
      );
      write(p.join(home, ".claude", "commands", "legacy.md"), "Legacy words");
      write(
        p.join(home, ".claude", "agents", "helper.md"),
        "---\nname: helper\ndescription: Helps\n---\nHelpful prompt\n",
      );
      write(
        p.join(home, ".claude.json"),
        jsonEncode({
          "mcpServers": {
            "fs": {
              "command": "npx",
              "args": ["-y", "server-fs"],
              "env": {"FS_TOKEN": "super-secret"},
            },
          },
        }),
      );
      write(
        p.join(project, ".mcp.json"),
        jsonEncode({
          "mcpServers": {
            "docs": {
              "url": "https://docs.example/mcp",
              "headers": {"Authorization": "Bearer super-secret"},
            },
          },
        }),
      );
      targets = _Targets();
      ledger = _Ledger();
      source = ClaudeImportSource(contextFor(targets, ledger));
    });

    test("scan counts what is there", () async {
      final scan = (await source.scan()).tools.single;
      expect(scan.found, isTrue);
      expect(scan.conversations, 1);
      expect(scan.projects.single.folder, project);
      expect(scan.instructions, 2);
      expect(scan.skills, 2);
      expect(scan.agents, 1);
      expect(scan.mcpServers, 2);
      expect(scan.alreadyImported, 0);
    });

    test(
      "import writes the words, prompts and servers, never secrets",
      () async {
        final report = await source.import(
          const ImportSelection(tools: {ImportTool.claude}),
        );
        final tool = report.tools.single;
        expect(tool.chats, 1);
        expect(tool.projects, 1);
        expect(tool.instructions, 2);
        expect(tool.skills, 2);
        expect(tool.agents, 1);
        expect(tool.mcpServers, 2);

        expect(targets.chats, hasLength(1));
        final chat = targets.chats.single;
        expect(chat.project, "proj");
        expect(chat.title, "Fix the bug");
        expect(textsOf(chat.records), ["Please fix the bug", "Sure\n\nDone"]);
        expect(chat.records.whereType<MessageRecord>().map((m) => m.role), [
          MessageRole.user,
          MessageRole.assistant,
        ]);
        expect(
          chat.records.whereType<TurnEndRecord>().single.reason,
          TurnEnd.done,
        );
        expect(
          textsOf(chat.records).every((t) => !t.contains("subagent")),
          isTrue,
        );

        expect(
          targets.instructions.map((i) => i.sourcePath),
          contains(p.join(home, ".claude", "CLAUDE.md")),
        );
        expect(
          targets.instructions.any((i) => i.projectFolder == project),
          isTrue,
        );

        final skill = targets.skills.firstWhere((s) => s.name == "my-skill");
        expect(skill.description, "Does things");
        expect(skill.metadata["argument-hint"], "x");
        expect(targets.skills.map((s) => s.name), contains("legacy"));
        expect(targets.agents.single.name, "helper");

        for (final server in targets.mcpServers) {
          expect(server.environment, isNot(contains("super-secret")));
          expect(server.headers, isNot(contains("super-secret")));
          expect(
            "${server.environment}${server.headers}",
            isNot(contains("secret")),
          );
        }
        expect(
          targets.mcpServers.firstWhere((s) => s.name == "fs").environment,
          ["FS_TOKEN"],
        );
        expect(targets.mcpServers.firstWhere((s) => s.name == "docs").headers, [
          "Authorization",
        ]);

        // A second run is a no-op: the ledger has it.
        final again = await source.import(
          const ImportSelection(tools: {ImportTool.claude}),
        );
        expect(again.tools.single.chats, 0);
        expect(again.tools.single.skipped, greaterThan(0));
        expect(targets.chats, hasLength(1));
        final scan = (await source.scan()).tools.single;
        expect(scan.alreadyImported, 1);
      },
    );
  });

  group("Codex", () {
    late String project;
    late _Targets targets;
    late _Ledger ledger;
    late CodexImportSource source;

    setUp(() {
      project = p.join(home, "proj");
      Directory(project).createSync(recursive: true);
      final session = p.join(
        home,
        ".codex",
        "sessions",
        "2026",
        "01",
        "01",
        "rollout-2026-01-01T00-00-00-abc.jsonl",
      );
      write(
        session,
        [
          jsonEncode({
            "timestamp": "2026-01-01T10:00:00Z",
            "type": "session_meta",
            "payload": {"id": "abc", "cwd": project},
          }),
          jsonEncode({
            "timestamp": "2026-01-01T10:00:01Z",
            "type": "response_item",
            "payload": {
              "type": "message",
              "role": "developer",
              "content": [
                {"type": "input_text", "text": "developer only"},
              ],
            },
          }),
          jsonEncode({
            "timestamp": "2026-01-01T10:00:02Z",
            "type": "response_item",
            "payload": {
              "type": "message",
              "role": "user",
              "content": [
                {"type": "input_text", "text": "Hello codex"},
              ],
            },
          }),
          jsonEncode({
            "timestamp": "2026-01-01T10:00:03Z",
            "type": "response_item",
            "payload": {"type": "reasoning", "encrypted_content": "opaque"},
          }),
          jsonEncode({
            "timestamp": "2026-01-01T10:00:04Z",
            "type": "response_item",
            "payload": {
              "type": "message",
              "role": "assistant",
              "content": [
                {"type": "output_text", "text": "Hi there"},
              ],
            },
          }),
        ].join("\n"),
      );
      final compressed = p.join(
        home,
        ".codex",
        "sessions",
        "2026",
        "01",
        "02",
        "rollout-2026-01-02T00-00-00-def.jsonl.zst",
      );
      final second = [
        {
          "type": "session_meta",
          "payload": {"id": "def", "cwd": project},
        },
        {
          "type": "response_item",
          "payload": {
            "type": "message",
            "role": "user",
            "content": [
              {"type": "input_text", "text": "Second session"},
            ],
          },
        },
        {
          "type": "response_item",
          "payload": {
            "type": "message",
            "role": "assistant",
            "content": [
              {"type": "output_text", "text": "Second reply"},
            ],
          },
        },
      ];
      File(compressed)
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(
          ZstdEncoder().encodeBytes(
            utf8.encode(second.map(jsonEncode).join("\n")),
          ),
        );

      final dbPath = p.join(home, ".codex", "state_5.sqlite");
      final db = sqlite.sqlite3.open(dbPath);
      db
        ..execute(
          "CREATE TABLE threads (id TEXT, rollout_path TEXT, cwd TEXT, "
          "title TEXT, first_user_message TEXT)",
        )
        ..execute("INSERT INTO threads VALUES (?, ?, ?, ?, ?)", [
          "abc",
          session,
          project,
          "Named thread",
          "Hello codex",
        ]);
      db.dispose();

      write(p.join(home, ".codex", "AGENTS.md"), "Codex global rules");
      write(p.join(project, "AGENTS.md"), "Codex project rules");
      write(
        p.join(home, ".agents", "skills", "codex-skill", "SKILL.md"),
        "---\nname: codex-skill\ndescription: Codex skill\n---\nBody\n",
      );
      write(
        p.join(home, ".codex", "agents", "reviewer.toml"),
        'name = "reviewer"\n'
        'description = "Reviews things"\n'
        'developer_instructions = """Be strict."""\n',
      );
      write(
        p.join(home, ".codex", "config.toml"),
        '[mcp_servers.docs]\n'
        'url = "https://docs.example/mcp"\n'
        '[mcp_servers.docs.http_headers]\n'
        'Authorization = "Bearer super-secret"\n',
      );

      targets = _Targets();
      ledger = _Ledger();
      source = CodexImportSource(contextFor(targets, ledger));
    });

    test("scan reads plain and zstd rollouts and counts", () async {
      final scan = (await source.scan()).tools.single;
      expect(scan.found, isTrue);
      expect(scan.conversations, 2);
      expect(scan.projects.single.folder, project);
      expect(scan.instructions, 2);
      expect(scan.skills, 1);
      expect(scan.agents, 1);
      expect(scan.mcpServers, 1);
    });

    test(
      "import maps messages, titles and leaves the database alone",
      () async {
        final dbPath = p.join(home, ".codex", "state_5.sqlite");
        final before = File(dbPath).readAsBytesSync();

        final report = await source.import(
          const ImportSelection(tools: {ImportTool.codex}),
        );
        final tool = report.tools.single;
        expect(tool.chats, 2);
        expect(tool.instructions, 2);
        expect(tool.skills, 1);
        expect(tool.agents, 1);
        expect(tool.mcpServers, 1);
        expect(tool.projects, 1);

        final named = targets.chats.firstWhere(
          (c) => c.title == "Named thread",
        );
        expect(named.project, "proj");
        expect(textsOf(named.records), ["Hello codex", "Hi there"]);

        final other = targets.chats.firstWhere(
          (c) => c.title == "Second session",
        );
        expect(textsOf(other.records), ["Second session", "Second reply"]);

        final server = targets.mcpServers.single;
        expect(server.name, "docs");
        expect(server.headers, ["Authorization"]);
        expect("${server.headers}", isNot(contains("super-secret")));

        final agent = targets.agents.single;
        expect(agent.name, "reviewer");
        expect(agent.description, "Reviews things");
        expect(agent.instructions, "Be strict.");

        // Read-only: the source database is byte-identical and no WAL was made.
        expect(File(dbPath).readAsBytesSync(), before);
        expect(File("$dbPath-wal").existsSync(), isFalse);
        expect(File("$dbPath-shm").existsSync(), isFalse);

        final again = await source.import(
          const ImportSelection(tools: {ImportTool.codex}),
        );
        expect(again.tools.single.chats, 0);
        expect(again.tools.single.skipped, greaterThanOrEqualTo(2));
      },
    );
  });
}

class _Ledger implements ImportLedgerPort {
  final _entries = <String>{};

  @override
  bool has(ImportTool tool, String sourceId) =>
      _entries.contains("${tool.name}:$sourceId");

  @override
  Future<void> record(ImportTool tool, String sourceId, {String? chat}) async {
    _entries.add("${tool.name}:$sourceId");
  }
}

class _Chat {
  const _Chat(this.project, this.title, this.records);

  final String? project;
  final String title;
  final List<ChatRecord> records;
}

class _Targets implements ImportTargets {
  final chats = <_Chat>[];
  final projects = <(String, bool)>[];
  final instructions = <ImportedInstructions>[];
  final skills = <ImportedSkill>[];
  final agents = <ImportedAgent>[];
  final mcpServers = <ImportedMcpServer>[];
  final _made = <String>{};

  @override
  Future<ProjectOutcome> projectFor(
    ImportedProject project, {
    required bool setFolder,
  }) async {
    projects.add((project.folder, setFolder));
    final created = _made.add(project.folder);
    return ProjectOutcome(project.name, created: created);
  }

  @override
  Future<ImportOutcome> addChat({
    required String? project,
    required String title,
    required List<ChatRecord> records,
  }) async {
    chats.add(_Chat(project, title, records));
    return ImportOutcome.imported(chat: "chat-${chats.length}");
  }

  @override
  Future<ImportOutcome> linkInstructions(
    ImportedInstructions instructions,
  ) async {
    this.instructions.add(instructions);
    return const ImportOutcome.imported();
  }

  @override
  Future<ImportOutcome> appendProjectInstructions(
    ImportedInstructions instructions,
  ) async {
    this.instructions.add(instructions);
    return const ImportOutcome.imported();
  }

  @override
  Future<ImportOutcome> addSkill(ImportedSkill skill) async {
    skills.add(skill);
    return const ImportOutcome.imported();
  }

  @override
  Future<ImportOutcome> addAgent(ImportedAgent agent) async {
    agents.add(agent);
    return const ImportOutcome.imported();
  }

  @override
  Future<ImportOutcome> addMcpServer(ImportedMcpServer server) async {
    mcpServers.add(server);
    return const ImportOutcome.imported();
  }

  @override
  Future<void> refresh() async {}
}
