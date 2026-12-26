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
import "package:entoli_core/model/import/import_source.dart";
import "package:entoli_core/model/import/import_targets.dart";
import "package:entoli_core/model/import/import_tool.dart";
import "package:entoli_core/model/import/import_types.dart";
import "package:entoli_core/model/import/prompt_importer.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/store/import/antigravity_import_source.dart";
import "package:entoli_core/store/import/claude_import_source.dart";
import "package:entoli_core/store/import/codex_import_source.dart";
import "package:entoli_core/store/import/mini_toml.dart";
import "package:entoli_core/store/import/t3code_import_source.dart";
import "package:entoli_app/app/import/import_sources.dart" show useSystemSqlite;

void main() {
  // As the app does on Linux: the runtime package has the versioned library.
  useSystemSqlite();

  test("MiniToml unescapes backslash pairs before a newline-escape", () {
    final parsed = MiniToml.parse('x = "C:\\\\new\\\\test"\ny = "\\u00e9"\n');
    expect(parsed["x"], r"C:\new\test");
    expect(parsed["y"], "\u00e9");
  });

  test("MiniToml drops a comment after a multi-line string closes", () {
    final parsed = MiniToml.parse('x = """\ntext\n""" # comment\ny = 1\n');
    expect(parsed["x"], "text\n");
    expect(parsed["y"], 1);
  });

  test("MiniToml keeps array-of-tables keys out of the previous table", () {
    final parsed = MiniToml.parse('[a]\nk = 1\n[[items]]\nk = 2\n');
    expect((parsed["a"] as Map)["k"], 1);
  });

  test("MiniToml keeps a # inside a multi-line string", () {
    final parsed = MiniToml.parse(
      'developer_instructions = """\n'
      "# Heading\n"
      "\n"
      "Use # for notes. # still text\n"
      '"""\n',
    );
    expect(
      parsed["developer_instructions"],
      "# Heading\n\nUse # for notes. # still text\n",
    );
  });

  test("MiniToml closes a multi-line string that ends in a quote", () {
    final parsed = MiniToml.parse('x = """hi""""\ny = 1\n');
    expect(parsed["x"], 'hi"');
    expect(parsed["y"], 1);
  });

  test("MiniToml keeps an escaped triple quote inside a multi-line string", () {
    final parsed = MiniToml.parse('x = """a\\"\\"\\"b"""\ny = 1\n');
    expect(parsed["x"], 'a"""b');
    expect(parsed["y"], 1);
  });

  test("MiniToml unescapes \\U, \\b, \\f and line continuations", () {
    final parsed = MiniToml.parse(
      'a = "\\U0001F600"\n'
      'b = "x\\by\\fz"\n'
      'c = "one\\\n  two"\n',
    );
    expect(parsed["a"], "😀");
    expect(parsed["b"], "x\by\fz");
    expect(parsed["c"], "onetwo");
  });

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
    targets: targets,
    conversations: ConversationImporter(ledger: ledger, targets: targets),
    prompts: PromptImporter(targets),
    excludedRoots: [p.join(tmp.path, "entoli-data")],
    env: const {"CODEX_HOME": ""},
  );

  Future<List<KindReport>> importAll(
    ImportSource source,
    ImportChoice selection,
  ) async => [
    await source.importChats(selection),
    await source.importInstructions(selection),
    await source.importSkills(selection),
    await source.importAgents(selection),
    await source.importMcpServers(selection),
  ];

  void createDb(String path, void Function(sqlite.Database) body) {
    final db = sqlite.sqlite3.open(path);
    try {
      body(db);
    } finally {
      db.dispose();
    }
  }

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
          // An injected record sits in the chain: the thread walks through it.
          "type": "user",
          "uuid": "m1",
          "parentUuid": "a1",
          "isMeta": true,
          "message": {"role": "user", "content": "injected metadata"},
        },
        {
          "type": "user",
          "uuid": "r1",
          "parentUuid": "m1",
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
        "---\nname: my-skill\ndescription: Does things\nlicense: MIT\n"
        "allowed-tools: Read\nargument-hint: x\n---\n"
        "Body of the skill.\n",
      );
      write(p.join(home, ".claude", "commands", "legacy.md"), "Legacy words");
      write(
        p.join(home, ".claude", "agents", "helper.md"),
        "---\nname: helper\ndescription: Helps\ntools: Read, Bash\n---\n"
        "Helpful prompt\n",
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
      final scan = (await source.scan()).single;
      expect(scan.found, isTrue);
      expect(scan.conversations, 1);
      expect(scan.projects.single.folder, project);
      expect(scan.instructions, 2);
      expect(scan.skills, 2);
      expect(scan.agents, 1);
      expect(scan.mcpServers, 2);
      expect(scan.alreadyImported, 0);
    });

    test("the set-folder tick reaches every project it makes", () async {
      const selection = ImportChoice(setProjectFolders: true);
      await importAll(source, selection);
      expect(targets.projects, isNotEmpty);
      expect(targets.projects.every((p) => p.$2), isTrue);
    });

    test(
      "import writes the words, prompts and servers, never secrets",
      () async {
        const selection = ImportChoice();
        final [chats, instructions, skills, agents, mcpServers] =
            await importAll(source, selection);
        expect(chats.imported, 1);
        expect(chats.projects, 1);
        expect(instructions.imported, 2);
        expect(skills.imported, 2);
        expect(agents.imported, 1);
        expect(mcpServers.imported, 2);
        for (final report in [
          chats,
          instructions,
          skills,
          agents,
          mcpServers,
        ]) {
          expect(report.incomplete, isFalse, reason: "${report.kind}");
        }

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
        expect(skill.license, "MIT");
        expect(skill.allowedTools, "Read");
        expect(skill.metadata["argument-hint"], "x");
        expect(targets.skills.map((s) => s.name), contains("legacy"));
        expect(targets.agents.single.name, "helper");
        expect(targets.agents.single.tools, {"Read", "Bash"});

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
        final again = await source.importChats(selection);
        expect(again.imported, 0);
        expect(again.skipped, 1);
        expect(targets.chats, hasLength(1));
        final scan = (await source.scan()).single;
        expect(scan.alreadyImported, 1);
      },
    );

    test("a custom title names the chat and the reminder is dropped", () async {
      final other = p.join(home, "other");
      Directory(other).createSync(recursive: true);
      final encoded = "-${other.substring(1).replaceAll("/", "-")}";
      write(
        p.join(home, ".claude", "projects", encoded, "s2.jsonl"),
        [
          {
            "type": "user",
            "uuid": "u1",
            "parentUuid": null,
            "cwd": other,
            "timestamp": "2026-01-02T10:00:00Z",
            "message": {
              "role": "user",
              "content": [
                {
                  "type": "text",
                  "text":
                      "<system-reminder>\nThe app's own note.\n"
                      "</system-reminder>\n\nReal question",
                },
              ],
            },
          },
          {
            "type": "assistant",
            "uuid": "a1",
            "parentUuid": "u1",
            "cwd": other,
            "timestamp": "2026-01-02T10:00:05Z",
            "message": {
              "role": "assistant",
              "content": [
                {"type": "text", "text": "An answer"},
              ],
            },
          },
          {"type": "custom-title", "customTitle": "Cool title"},
        ].map(jsonEncode).join("\n"),
      );

      final scan = (await source.scan()).single;
      expect(scan.conversations, 2);

      await source.importChats(const ImportChoice());
      final chat = targets.chats.firstWhere((c) => c.title == "Cool title");
      expect(textsOf(chat.records), ["Real question", "An answer"]);
    });

    test("a Claude Desktop scratch workspace is not a project", () async {
      final scratch = p.join(
        home,
        "Library",
        "Application Support",
        "Claude",
        "scratch-workspaces",
        "s",
      );
      Directory(scratch).createSync(recursive: true);
      final encoded = "-${scratch.substring(1).replaceAll("/", "-")}";
      write(
        p.join(home, ".claude", "projects", encoded, "s3.jsonl"),
        [
          {
            "type": "user",
            "uuid": "u1",
            "parentUuid": null,
            "cwd": scratch,
            "timestamp": "2026-01-03T10:00:00Z",
            "message": {"role": "user", "content": "No folder question"},
          },
          {
            "type": "assistant",
            "uuid": "a1",
            "parentUuid": "u1",
            "cwd": scratch,
            "timestamp": "2026-01-03T10:00:05Z",
            "message": {"role": "assistant", "content": "An answer"},
          },
        ].map(jsonEncode).join("\n"),
      );

      final scan = (await source.scan()).single;
      expect(scan.projects.single.folder, project);
      await source.importChats(const ImportChoice());
      final chat = targets.chats.firstWhere(
        (c) => c.title == "No folder question",
      );
      expect(chat.project, isNull);
    });

    test(
      "a refused ~/.claude.json project does not leak MCP globally",
      () async {
        final scratch = p.join(home, ".claude", "scratch");
        Directory(scratch).createSync(recursive: true);
        write(
          p.join(home, ".claude.json"),
          jsonEncode({
            "projects": {
              scratch: {
                "mcpServers": {
                  "leaky": {"command": "node"},
                },
              },
              p.join(home, "gone"): {
                "mcpServers": {
                  "stale": {"command": "node"},
                },
              },
            },
          }),
        );
        final data = await source.read();
        expect(data.mcpServers.where((s) => s.projectFolder == null), isEmpty);
        expect(data.mcpServers.map((s) => s.name), isNot(contains("leaky")));
        expect(data.mcpServers.map((s) => s.name), isNot(contains("stale")));
      },
    );

    test("a ~/.claude.json project is scanned without a session log", () async {
      final other = p.join(home, "other-project");
      Directory(other).createSync(recursive: true);
      write(p.join(other, "CLAUDE.md"), "Other project rules");
      write(
        p.join(home, ".claude.json"),
        jsonEncode({
          "projects": {
            other: {
              "mcpServers": {
                "scoped": {"command": "node"},
              },
            },
          },
        }),
      );
      final data = await source.read();
      expect(
        data.instructions
            .where((i) => i.projectFolder == other)
            .map((i) => i.text),
        ["Other project rules"],
      );
      expect(
        data.mcpServers
            .where((s) => s.projectFolder == other)
            .map((s) => s.name),
        ["scoped"],
      );
    });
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
            "timestamp": "2026-01-01T10:00:01Z",
            "type": "response_item",
            "payload": {
              "type": "message",
              "role": "user",
              "content": [
                {
                  "type": "input_text",
                  "text":
                      "<environment_context>\n  <cwd>/tmp</cwd>\n"
                      "</environment_context>",
                },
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
        'bearer_token_env_var = "DOCS_TOKEN"\n'
        '[mcp_servers.docs.http_headers]\n'
        'Authorization = "Bearer super-secret"\n'
        '[mcp_servers.local]\n'
        'command = "node"\n'
        'env_vars = ["LOCAL_TOKEN"]\n',
      );

      targets = _Targets();
      ledger = _Ledger();
      source = CodexImportSource(contextFor(targets, ledger));
    });

    test("scan reads plain and zstd rollouts and counts", () async {
      final scan = (await source.scan()).single;
      expect(scan.found, isTrue);
      expect(scan.conversations, 2);
      expect(scan.projects.single.folder, project);
      expect(scan.instructions, 2);
      expect(scan.skills, 1);
      expect(scan.agents, 1);
      expect(scan.mcpServers, 2);
    });

    test("a cwd inside another tool's directory is not a project", () async {
      // What T3Code does: its worktrees live under `~/.t3/scratch`.
      final worktree = p.join(home, ".t3", "scratch", "worktree");
      Directory(worktree).createSync(recursive: true);
      write(
        p.join(
          home,
          ".codex",
          "sessions",
          "2026",
          "01",
          "03",
          "rollout-2026-01-03T00-00-00-ghi.jsonl",
        ),
        [
          jsonEncode({
            "type": "session_meta",
            "payload": {"id": "ghi", "cwd": worktree},
          }),
          jsonEncode({
            "type": "response_item",
            "payload": {
              "type": "message",
              "role": "user",
              "content": [
                {"type": "input_text", "text": "T3 worktree"},
              ],
            },
          }),
          jsonEncode({
            "type": "response_item",
            "payload": {
              "type": "message",
              "role": "assistant",
              "content": [
                {"type": "output_text", "text": "T3 reply"},
              ],
            },
          }),
        ].join("\n"),
      );

      final scan = (await source.scan()).single;
      expect(scan.projects.single.folder, project);
      await source.importChats(const ImportChoice());
      final chat = targets.chats.firstWhere((c) => c.title == "T3 worktree");
      expect(chat.project, isNull);
    });

    test(
      "import maps messages, titles and leaves the database alone",
      () async {
        final dbPath = p.join(home, ".codex", "state_5.sqlite");
        final before = File(dbPath).readAsBytesSync();

        const selection = ImportChoice();
        final [chats, instructions, skills, agents, mcpServers] =
            await importAll(source, selection);
        expect(chats.imported, 2);
        expect(chats.projects, 1);
        expect(instructions.imported, 2);
        expect(skills.imported, 1);
        expect(agents.imported, 1);
        expect(mcpServers.imported, 2);
        for (final report in [
          chats,
          instructions,
          skills,
          agents,
          mcpServers,
        ]) {
          expect(report.incomplete, isFalse, reason: "${report.kind}");
        }

        final named = targets.chats.firstWhere(
          (c) => c.title == "Named thread",
        );
        expect(named.project, "proj");
        expect(textsOf(named.records), ["Hello codex", "Hi there"]);

        final other = targets.chats.firstWhere(
          (c) => c.title == "Second session",
        );
        expect(textsOf(other.records), ["Second session", "Second reply"]);

        final docs = targets.mcpServers.firstWhere((s) => s.name == "docs");
        expect(docs.headers, ["Authorization"]);
        expect(docs.environment, isEmpty);
        expect("${docs.headers}", isNot(contains("super-secret")));
        final local = targets.mcpServers.firstWhere((s) => s.name == "local");
        expect(local.command, "node");
        expect(local.environment, ["LOCAL_TOKEN"]);

        final agent = targets.agents.single;
        expect(agent.name, "reviewer");
        expect(agent.description, "Reviews things");
        expect(agent.instructions, "Be strict.");

        // Read-only: the source database is byte-identical and no WAL was made.
        expect(File(dbPath).readAsBytesSync(), before);
        expect(File("$dbPath-wal").existsSync(), isFalse);
        expect(File("$dbPath-shm").existsSync(), isFalse);

        final again = await source.importChats(selection);
        expect(again.imported, 0);
        expect(again.skipped, 2);
      },
    );

    test(
      "a chat that throws is one failure and the rest still import",
      () async {
        targets.throwing.add("Named thread");
        final chats = await source.importChats(const ImportChoice());
        expect(chats.imported, 1);
        expect(chats.failed, 1);
        expect(chats.issues, contains(contains("Named thread")));
        expect(targets.chats.single.title, "Second session");
      },
    );

    test("a database without a threads table is reported", () async {
      final dbPath = p.join(home, ".codex", "state_5.sqlite");
      File(dbPath).deleteSync();
      final db = sqlite.sqlite3.open(dbPath);
      try {
        db.execute("CREATE TABLE something_else (id TEXT)");
      } finally {
        db.dispose();
      }

      final scan = (await source.scan()).single;
      expect(scan.issues, contains(contains("has no threads table")));
      expect(scan.conversations, 2);

      final chats = await source.importChats(const ImportChoice());
      expect(chats.imported, 2);
      expect(chats.issues, contains(contains("has no threads table")));
      expect(chats.incomplete, isTrue);
    });

    test("a WAL-mode database with no -wal beside it reads", () async {
      // What Codex leaves after closing: the header says WAL, and the -wal and
      // -shm are gone. Opened read-only that is CANTOPEN.
      final dbPath = p.join(home, ".codex", "state_5.sqlite");
      createDb(dbPath, (db) {
        db
          ..execute("PRAGMA journal_mode = WAL")
          ..execute("UPDATE threads SET title = 'Wal thread'")
          ..execute("PRAGMA wal_checkpoint(TRUNCATE)");
      });
      for (final suffix in const ["-wal", "-shm"]) {
        final side = File("$dbPath$suffix");
        if (side.existsSync()) side.deleteSync();
      }
      expect(File("$dbPath-wal").existsSync(), isFalse);
      expect(File("$dbPath-shm").existsSync(), isFalse);

      final scan = (await source.scan()).single;
      expect(scan.issues, isEmpty);
      expect(scan.conversations, 2);

      final chats = await source.importChats(const ImportChoice());
      expect(chats.issues, isEmpty);
      expect(chats.imported, 2);
      expect(targets.chats.map((c) => c.title), contains("Wal thread"));
    });
  });

  group("T3Code", () {
    late String project;
    late String root;
    late _Targets targets;
    late _Ledger ledger;
    late T3CodeImportSource source;

    setUp(() {
      project = p.join(home, "proj");
      Directory(project).createSync(recursive: true);
      root = p.join(home, ".t3", "userdata");
      Directory(root).createSync(recursive: true);
      write(
        p.join(root, "settings.json"),
        jsonEncode({
          "mcpServers": {
            "t3mcp": {"url": "https://t3.example/mcp"},
          },
        }),
      );
      createDb(p.join(root, "state.sqlite"), (db) {
        db
          ..execute(
            "CREATE TABLE projection_threads "
            "(thread_id TEXT, project_id TEXT, title TEXT)",
          )
          ..execute(
            "CREATE TABLE projection_thread_messages (message_id TEXT, "
            "thread_id TEXT, role TEXT, text TEXT, created_at INTEGER)",
          )
          ..execute(
            "CREATE TABLE projection_projects "
            "(project_id TEXT, title TEXT, workspace_root TEXT)",
          )
          ..execute("INSERT INTO projection_projects VALUES (?, ?, ?)", [
            "p1",
            "Project",
            project,
          ])
          ..execute("INSERT INTO projection_threads VALUES (?, ?, ?)", [
            "t1",
            "p1",
            "T3 chat",
          ])
          ..execute(
            "INSERT INTO projection_thread_messages VALUES (?, ?, ?, ?, ?)",
            ["m1", "t1", "user", "Hello t3", 1767261600000],
          )
          ..execute(
            "INSERT INTO projection_thread_messages VALUES (?, ?, ?, ?, ?)",
            ["m2", "t1", "assistant", "Hi from t3", 1767261601000],
          );
      });
      createDb(p.join(root, "statev2.sqlite"), (db) {
        db
          ..execute(
            "CREATE TABLE orchestration_v2_projection_threads "
            "(thread_id TEXT, project_id TEXT, title TEXT, "
            "default_provider TEXT)",
          )
          ..execute(
            "CREATE TABLE orchestration_v2_projection_messages "
            "(message_id TEXT, thread_id TEXT, role TEXT, payload_json TEXT, "
            "created_at INTEGER)",
          )
          ..execute(
            "CREATE TABLE orchestration_v2_legacy_imports (thread_id TEXT)",
          )
          ..execute(
            "CREATE TABLE orchestration_v2_projection_provider_threads "
            "(provider_thread_id TEXT, thread_id TEXT, provider TEXT, "
            "provider_session_id TEXT, payload_json TEXT)",
          )
          ..execute(
            "CREATE TABLE projection_projects "
            "(project_id TEXT, title TEXT, workspace_root TEXT)",
          )
          ..execute("INSERT INTO projection_projects VALUES (?, ?, ?)", [
            "p1",
            "Project",
            project,
          ])
          // The thread V1 already had: imported once.
          ..execute(
            "INSERT INTO orchestration_v2_projection_threads VALUES "
            "(?, ?, ?, ?)",
            ["t1", "p1", "T3 chat", "codex"],
          )
          // A thread V2 marks as imported from a Claude session the ledger
          // holds; its provider thread names that session as its native ref.
          ..execute(
            "INSERT INTO orchestration_v2_projection_threads VALUES "
            "(?, ?, ?, ?)",
            ["t2", "p1", "Claude copy", "claude"],
          )
          ..execute(
            "INSERT INTO orchestration_v2_projection_messages VALUES "
            "(?, ?, ?, ?, ?)",
            [
              "m3",
              "t2",
              "user",
              jsonEncode({"text": "From Claude"}),
              1767261602000,
            ],
          )
          ..execute("INSERT INTO orchestration_v2_legacy_imports VALUES (?)", [
            "t2",
          ])
          ..execute(
            "INSERT INTO orchestration_v2_projection_provider_threads VALUES "
            "(?, ?, ?, ?, ?)",
            [
              "pt2",
              "t2",
              "claude",
              "provider-session:claude",
              jsonEncode({
                "nativeThreadRef": {"nativeId": "claude-session-1"},
              }),
            ],
          )
          // A thread V2 marks as a Codex import the ledger already holds.
          ..execute(
            "INSERT INTO orchestration_v2_projection_threads VALUES "
            "(?, ?, ?, ?)",
            ["t3", "p1", "Codex copy", "codex"],
          )
          ..execute(
            "INSERT INTO orchestration_v2_projection_messages VALUES "
            "(?, ?, ?, ?, ?)",
            [
              "m4",
              "t3",
              "user",
              jsonEncode({"text": "From Codex"}),
              1767261603000,
            ],
          )
          ..execute("INSERT INTO orchestration_v2_legacy_imports VALUES (?)", [
            "t3",
          ])
          ..execute(
            "INSERT INTO orchestration_v2_projection_provider_threads VALUES "
            "(?, ?, ?, ?, ?)",
            [
              "pt3",
              "t3",
              "codex",
              "provider-session:codex",
              jsonEncode({
                "nativeThreadRef": {"nativeId": "codex-session-1"},
              }),
            ],
          )
          // A plain V2 thread, whose Codex session the ledger does not hold.
          ..execute(
            "INSERT INTO orchestration_v2_projection_threads VALUES "
            "(?, ?, ?, ?)",
            ["t4", "p1", "Second T3 chat", "codex"],
          )
          ..execute(
            "INSERT INTO orchestration_v2_projection_messages VALUES "
            "(?, ?, ?, ?, ?)",
            [
              "m5",
              "t4",
              "user",
              jsonEncode({"text": "Hello again"}),
              1767261604000,
            ],
          )
          ..execute(
            "INSERT INTO orchestration_v2_projection_messages VALUES "
            "(?, ?, ?, ?, ?)",
            [
              "m6",
              "t4",
              "assistant",
              jsonEncode({"text": "Reply again"}),
              1767261605000,
            ],
          )
          ..execute(
            "INSERT INTO orchestration_v2_projection_provider_threads VALUES "
            "(?, ?, ?, ?, ?)",
            [
              "pt4",
              "t4",
              "codex",
              "provider-session:codex",
              jsonEncode({
                "nativeThreadRef": {"nativeId": "codex-native-4"},
              }),
            ],
          );
      });
      targets = _Targets();
      ledger = _Ledger()
        ..seed(ImportTool.claude, "claude-session-1")
        ..seed(ImportTool.codex, "codex-session-1");
      source = T3CodeImportSource(contextFor(targets, ledger));
    });

    test(
      "scan reads V1 and V2 once, counting the sessions already imported",
      () async {
        final scan = (await source.scan()).single;
        expect(scan.found, isTrue);
        expect(scan.conversations, 4);
        // The two threads whose origin session the ledger holds.
        expect(scan.alreadyImported, 2);
        expect(scan.projects.single.folder, project);
        expect(scan.mcpServers, 1);
        expect(scan.issues, isEmpty);
      },
    );

    test(
      "a project inside the tool's own directory is not a project",
      () async {
        // T3Code's "No project" bucket has its workspace in `~/.t3/scratch`.
        final scratch = p.join(home, ".t3", "scratch");
        Directory(scratch).createSync(recursive: true);
        createDb(p.join(root, "statev2.sqlite"), (db) {
          db
            ..execute("INSERT INTO projection_projects VALUES (?, ?, ?)", [
              "p2",
              "No project",
              scratch,
            ])
            ..execute(
              "INSERT INTO orchestration_v2_projection_threads VALUES "
              "(?, ?, ?, ?)",
              ["t5", "p2", "Scratch chat", "codex"],
            )
            ..execute(
              "INSERT INTO orchestration_v2_projection_messages VALUES "
              "(?, ?, ?, ?, ?)",
              [
                "m7",
                "t5",
                "user",
                jsonEncode({"text": "In scratch"}),
                1767261606000,
              ],
            );
        });

        final scan = (await source.scan()).single;
        expect(scan.conversations, 5);
        expect(scan.projects.single.folder, project);
        await source.importChats(const ImportChoice());
        final chat = targets.chats.firstWhere((c) => c.title == "Scratch chat");
        expect(chat.project, isNull);
      },
    );

    test(
      "import maps both schemas and never writes in the tool's folder",
      () async {
        final v1 = p.join(root, "state.sqlite");
        final v2 = p.join(root, "statev2.sqlite");
        final beforeV1 = File(v1).readAsBytesSync();
        final beforeV2 = File(v2).readAsBytesSync();

        const selection = ImportChoice();
        final chats = await source.importChats(selection);
        final mcpServers = await source.importMcpServers(selection);
        expect(chats.imported, 2);
        expect(chats.issues, isEmpty);
        expect(mcpServers.imported, 1);

        final titles = targets.chats.map((c) => c.title).toList();
        expect(titles, containsAll(["T3 chat", "Second T3 chat"]));
        expect(titles, isNot(contains("Claude copy")));
        expect(titles, isNot(contains("Codex copy")));
        final first = targets.chats.firstWhere((c) => c.title == "T3 chat");
        expect(first.project, "proj");
        expect(textsOf(first.records), ["Hello t3", "Hi from t3"]);
        final second = targets.chats.firstWhere(
          (c) => c.title == "Second T3 chat",
        );
        expect(textsOf(second.records), ["Hello again", "Reply again"]);

        expect(targets.mcpServers.single.name, "t3mcp");
        expect(File(v1).readAsBytesSync(), beforeV1);
        expect(File(v2).readAsBytesSync(), beforeV2);
        expect(File("$v1-wal").existsSync(), isFalse);
        expect(File("$v1-shm").existsSync(), isFalse);
        expect(File("$v2-wal").existsSync(), isFalse);
        expect(File("$v2-shm").existsSync(), isFalse);
      },
    );

    test("a database with a WAL beside it opens from a copy", () async {
      final v1 = p.join(root, "state.sqlite");
      // Left open and un-checkpointed: the -wal file holds the rows, and a
      // final close checkpoints and removes it on some SQLite builds.
      final db = sqlite.sqlite3.open(v1);
      try {
        db
          ..execute("PRAGMA journal_mode = WAL")
          ..execute("INSERT INTO projection_threads VALUES (?, ?, ?)", [
            "t9",
            "p1",
            "WAL chat",
          ])
          ..execute(
            "INSERT INTO projection_thread_messages VALUES (?, ?, ?, ?, ?)",
            ["m9", "t9", "user", "Held in the wal", 1767261609000],
          );
        final wal = File("$v1-wal");
        expect(wal.existsSync(), isTrue);
        final walBefore = wal.readAsBytesSync();
        final beside = Directory(root).listSync().map((e) => e.path).toSet();

        final scan = (await source.scan()).single;
        expect(scan.conversations, 5);
        expect(wal.readAsBytesSync(), walBefore);
        // Nothing new beside the user's database: no -wal, -shm or journal.
        expect(Directory(root).listSync().map((e) => e.path).toSet(), beside);
      } finally {
        db.dispose();
      }
    });

    test("a database without a messages table is reported", () async {
      File(p.join(root, "state.sqlite")).deleteSync();
      createDb(p.join(root, "state.sqlite"), (db) {
        db.execute(
          "CREATE TABLE projection_threads (id TEXT, title TEXT, cwd TEXT)",
        );
        db.execute(
          "INSERT INTO projection_threads VALUES ('t1', 'T3 chat', ?)",
          [project],
        );
      });
      File(p.join(root, "statev2.sqlite")).deleteSync();

      final chats = await source.importChats(const ImportChoice());
      expect(chats.imported, 0);
      expect(chats.issues, contains(contains("has no messages table")));
      expect(chats.incomplete, isTrue);
    });

    test("a messages table without its text column is reported", () async {
      File(p.join(root, "state.sqlite")).deleteSync();
      createDb(p.join(root, "state.sqlite"), (db) {
        db.execute(
          "CREATE TABLE projection_threads (id TEXT, title TEXT, cwd TEXT)",
        );
        db.execute(
          "CREATE TABLE projection_thread_messages "
          "(thread_id TEXT, role TEXT)",
        );
        db.execute(
          "INSERT INTO projection_threads VALUES ('t1', 'T3 chat', ?)",
          [project],
        );
      });
      File(p.join(root, "statev2.sqlite")).deleteSync();

      final chats = await source.importChats(const ImportChoice());
      expect(chats.imported, 0);
      expect(chats.issues, contains(contains("has no text column")));
      expect(chats.incomplete, isTrue);
    });
  });

  group("Antigravity", () {
    late String project;
    late String root;
    late _Targets targets;
    late _Ledger ledger;
    late AntigravityImportSource source;

    setUp(() {
      project = p.join(home, "proj");
      Directory(project).createSync(recursive: true);
      root = p.join(home, ".gemini", "antigravity-cli");
      write(
        p.join(root, "history.jsonl"),
        [
          jsonEncode({
            "display": "Antigravity chat",
            "timestamp": "2026-01-03T10:00:00Z",
            "workspace": project,
            "conversationId": "conv-1",
          }),
        ].join("\n"),
      );
      write(
        p.join(
          root,
          "brain",
          "conv-1",
          ".system_generated",
          "logs",
          "transcript_full.jsonl",
        ),
        [
          jsonEncode({
            "step_index": 0,
            "source": "USER_EXPLICIT",
            "type": "content",
            "content": "<USER_REQUEST>Fix the app</USER_REQUEST>",
          }),
          jsonEncode({
            "step_index": 1,
            "source": "MODEL",
            "type": "content",
            "content": "",
            "thinking": "thinking hard",
            "tool_calls": [
              {"name": "run"},
            ],
          }),
          jsonEncode({
            "step_index": 2,
            "source": "MODEL",
            "type": "content",
            "content": "Working on it",
            "thinking": "more thinking",
          }),
          jsonEncode({
            "step_index": 3,
            "source": "MODEL",
            "type": "tool_result",
            "content": "Created At: x\nCompleted At: y",
          }),
        ].join("\n"),
      );
      write(
        p.join(home, ".gemini", "config", "mcp_config.json"),
        jsonEncode({
          "mcpServers": {
            "ag": {
              "command": "node",
              "args": ["server.js"],
              "env": {"AG_KEY": "super-secret"},
            },
          },
        }),
      );
      targets = _Targets();
      ledger = _Ledger();
      source = AntigravityImportSource(contextFor(targets, ledger));
    });

    test("scan finds the conversation and the MCP server", () async {
      final scan = (await source.scan()).single;
      expect(scan.found, isTrue);
      expect(scan.conversations, 1);
      expect(scan.projects.single.folder, project);
      expect(scan.mcpServers, 1);
    });

    test(
      "import strips the request wrapper and drops thinking/tools",
      () async {
        const selection = ImportChoice();
        final chats = await source.importChats(selection);
        final mcpServers = await source.importMcpServers(selection);
        expect(chats.imported, 1);
        expect(chats.projects, 1);
        expect(mcpServers.imported, 1);
        expect(chats.incomplete, isFalse);
        expect(mcpServers.incomplete, isFalse);

        final chat = targets.chats.single;
        expect(chat.title, "Antigravity chat");
        expect(chat.project, "proj");
        expect(textsOf(chat.records), ["Fix the app", "Working on it"]);

        final server = targets.mcpServers.single;
        expect(server.name, "ag");
        expect(server.command, "node");
        expect(server.arguments, ["server.js"]);
        expect(server.environment, ["AG_KEY"]);
        expect("${server.environment}", isNot(contains("super-secret")));
      },
    );

    test("the app's store is read, with its summaries and wrappers", () async {
      final app = p.join(home, ".gemini", "antigravity");
      final other = p.join(home, "app-proj");
      Directory(other).createSync(recursive: true);
      write(
        p.join(
          app,
          "brain",
          "conv-2",
          ".system_generated",
          "logs",
          "transcript_full.jsonl",
        ),
        [
          {
            "step_index": 0,
            "source": "USER_EXPLICIT",
            "type": "USER_INPUT",
            "created_at": "2026-01-03T10:00:00Z",
            "content":
                "<USER_REQUEST>\nWhat is up?\n</USER_REQUEST>\n"
                "<ADDITIONAL_METADATA>\nThe time is now.\n"
                "</ADDITIONAL_METADATA>\n"
                "<USER_SETTINGS_CHANGE>\nChanged a setting.\n"
                "</USER_SETTINGS_CHANGE>",
          },
          {
            "step_index": 1,
            "source": "MODEL",
            "type": "PLANNER_RESPONSE",
            "created_at": "2026-01-03T10:00:01Z",
            "content": "Not much",
          },
        ].map(jsonEncode).join("\n"),
      );
      createDb(p.join(app, "conversation_summaries.db"), (db) {
        db
          ..execute(
            "CREATE TABLE conversation_summaries "
            "(conversation_id TEXT, title TEXT, workspace_uris TEXT)",
          )
          ..execute("INSERT INTO conversation_summaries VALUES (?, ?, ?)", [
            "conv-2",
            "Desktop chat",
            jsonEncode(["file://$other"]),
          ])
          // A URI with a host names no path here: it is skipped, not thrown
          // out of the read.
          ..execute("INSERT INTO conversation_summaries VALUES (?, ?, ?)", [
            "conv-3",
            "Remote workspace",
            jsonEncode(["file://somehost/proj"]),
          ]);
      });

      final scan = (await source.scan()).single;
      expect(scan.found, isTrue);
      expect(scan.conversations, 2);
      expect(scan.issues, isEmpty);
      expect(scan.projects.map((p) => p.folder), contains(other));

      await source.importChats(const ImportChoice());
      final chat = targets.chats.firstWhere((c) => c.title == "Desktop chat");
      expect(chat.project, "app-proj");
      expect(textsOf(chat.records), ["What is up?", "Not much"]);
      final first = chat.records.whereType<MessageRecord>().first;
      expect(first.createdAt.toUtc(), DateTime.utc(2026, 1, 3, 10));
    });

    test("an empty MCP config is not an error", () async {
      write(p.join(home, ".gemini", "config", "mcp_config.json"), "");
      final scan = (await source.scan()).single;
      expect(scan.issues, isEmpty);
      expect(scan.mcpServers, 0);
    });
  });
}

class _Ledger implements ImportLedgerPort {
  final _entries = <String>{};
  final _projects = <String, String>{};

  void seed(ImportTool tool, String sourceId) =>
      _entries.add(ImportLedger.keyOf(tool, sourceId));

  @override
  bool has(ImportTool tool, String sourceId) =>
      _entries.contains(ImportLedger.keyOf(tool, sourceId));

  @override
  Future<void> record(ImportTool tool, String sourceId, {String? chat}) async {
    _entries.add(ImportLedger.keyOf(tool, sourceId));
  }

  @override
  String? projectAt(String folder) => _projects[folder];

  @override
  Future<void> recordProject(String folder, String name) async {
    _projects[folder] = name;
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
  final throwing = <String>{};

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
    if (throwing.contains(title)) throw StateError("$title failed");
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
