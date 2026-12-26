import "dart:io";

import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;
import "package:entoli_app/app/import/app_import_targets.dart";
import "package:entoli_app/app/import/import_sources.dart";
import "package:entoli_app/app/prompts/agent_files.dart";
import "package:entoli_app/app/prompts/skill_files.dart";
import "package:entoli_app/app/settings/mcp_servers.dart";
import "package:entoli_app/app/settings/scope.dart"
    show AppAddress, ProjectAddress;
import "package:entoli_app/providers.dart";
import "package:entoli_core/model/chat_log.dart";
import "package:entoli_core/model/import/import_context.dart";
import "package:entoli_core/model/import/import_tool.dart";
import "package:entoli_core/model/import/import_types.dart";
import "package:entoli_core/model/mcp_server_config.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/project_settings.dart";

import "../harness.dart";

void main() {
  late TestApp app;
  late AppImportTargets targets;
  late ImportContext context;
  late Directory root;

  setUp(() {
    app = TestApp.create();
    root = Directory.systemTemp.createTempSync("entoli-import-app");
    context = app.container.read(importContextProvider);
    targets = context.targets as AppImportTargets;
  });

  tearDown(() async {
    app.dispose();
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  String folder(String name) {
    final dir = Directory(p.join(root.path, name))..createSync(recursive: true);
    return dir.path;
  }

  test("a project is made once per folder and merged after that", () async {
    final dir = folder("my-project");
    final first = await targets.projectFor(
      ImportedProject(folder: dir, name: "My Project!"),
      setFolder: false,
    );
    expect(first.failed, isFalse);
    expect(first.created, isTrue);
    expect(first.name, "My-Project");

    final second = await targets.projectFor(
      ImportedProject(folder: dir, name: "Another Name"),
      setFolder: false,
    );
    expect(second.created, isFalse);
    expect(second.name, "My-Project");

    // Another folder with the same name gets a free one.
    final other = folder("second");
    final third = await targets.projectFor(
      ImportedProject(folder: other, name: "My Project!"),
      setFolder: false,
    );
    expect(third.created, isTrue);
    expect(third.name, "My-Project-2");

    // No project folder without the user's say-so.
    expect(
      ProjectSettings.load(app.config, project: "My-Project").projectFolder,
      isNull,
    );

    // With it, the folder is set — the same grant a picked folder is.
    final grantFolder = folder("third");
    final granted = await targets.projectFor(
      ImportedProject(folder: grantFolder, name: "Third"),
      setFolder: true,
    );
    expect(granted.created, isTrue);
    expect(
      ProjectSettings.load(app.config, project: granted.name!).projectFolder,
      grantFolder,
    );

    // The same folder again is still the one project, and asking for the
    // grant on a project placed without one sets it.
    final again = await targets.projectFor(
      ImportedProject(folder: dir, name: "My Project!"),
      setFolder: true,
    );
    expect(again.created, isFalse);
    expect(again.name, first.name);
    expect(
      ProjectSettings.load(app.config, project: first.name!).projectFolder,
      dir,
    );
  });

  test(
    "a project folder that overlaps the data directory is refused",
    () async {
      final inside = Directory(p.join(app.config.dataDir, "inside"))
        ..createSync(recursive: true);
      final outcome = await targets.projectFor(
        ImportedProject(folder: inside.path, name: "Inside"),
        setFolder: true,
      );
      expect(outcome.created, isTrue);
      expect(outcome.note, isNotNull);
      expect(
        ProjectSettings.load(app.config, project: outcome.name!).projectFolder,
        isNull,
      );
    },
  );

  test("a project without a folder is found again after a refresh", () async {
    final dir = folder("kept");
    final first = await targets.projectFor(
      ImportedProject(folder: dir, name: "Kept"),
      setFolder: false,
    );
    expect(first.created, isTrue);
    await targets.refresh();
    final again = await targets.projectFor(
      ImportedProject(folder: dir, name: "Kept"),
      setFolder: false,
    );
    expect(again.created, isFalse);
    expect(again.name, first.name);
  });

  test(
    "a project's skill, agent and MCP server land in that project",
    () async {
      final dir = folder("scoped");
      final outcome = await targets.projectFor(
        ImportedProject(folder: dir, name: "Scoped"),
        setFolder: false,
      );
      final project = outcome.name!;

      final skill = await targets.addSkill(
        ImportedSkill(
          name: "scoped-skill",
          body: "Do the thing.",
          sourcePath: "/x/SKILL.md",
          description: "Does a thing",
          projectFolder: dir,
        ),
      );
      expect(skill.imported, isTrue);
      expect(
        SkillFiles(
          app.config,
          project: project,
        ).has("scoped-skill", target: project),
        isTrue,
      );
      expect(SkillFiles(app.config).has("scoped-skill"), isFalse);

      final agent = await targets.addAgent(
        ImportedAgent(
          name: "scoped-agent",
          instructions: "Do it.",
          sourcePath: "/x/agent.md",
          projectFolder: dir,
        ),
      );
      expect(agent.imported, isTrue);
      expect(
        AgentFiles(app.config, project: project).has("scoped-agent"),
        isTrue,
      );
      expect(AgentFiles(app.config).has("scoped-agent"), isFalse);

      final server = await targets.addMcpServer(
        ImportedMcpServer(name: "scoped", command: "node", projectFolder: dir),
      );
      expect(server.imported, isTrue);
      final lists = app.container.read(mcpServerListsProvider);
      expect(
        lists.own(ProjectAddress(project)).any((s) => s.name == "scoped"),
        isTrue,
      );
      expect(
        lists.own(const AppAddress()).any((s) => s.name == "scoped"),
        isFalse,
      );
    },
  );

  test(
    "a chat is written, readable and idempotent through the ledger",
    () async {
      final dir = folder("proj");
      final project = await targets.projectFor(
        ImportedProject(folder: dir, name: "proj"),
        setFolder: false,
      );
      await app.container.read(importLedgerStoreProvider).load();
      final conversation = ImportedConversation(
        sourceId: "session-1",
        title: "Imported chat",
        projectFolder: dir,
        messages: const [
          ImportedMessage(fromUser: true, text: "Hello"),
          ImportedMessage(fromUser: false, text: "Hi"),
        ],
      );
      const selection = ImportChoice();

      final first = await context.conversations.importOne(
        ImportTool.claude,
        conversation,
        selection,
      );
      expect(first.imported, isTrue);
      expect(first.chat, isNotNull);

      final repo = app.container.read(chatRepositoryProvider);
      final records = await repo.readRecords(first.chat!);
      expect(
        records.whereType<PartRecord>().map((r) => (r.part as TextPart).text),
        ["Hello", "Hi"],
      );
      final state = await repo.loadState(first.chat!);
      expect(state?.project, project.name);
      expect(state?.title, "Imported chat");

      final again = await context.conversations.importOne(
        ImportTool.claude,
        conversation,
        selection,
      );
      expect(again.imported, isFalse);
      expect(again.note, "already imported");

      final store = app.container.read(importLedgerStoreProvider);
      await store.load();
      expect(store.has(ImportTool.claude, "session-1"), isTrue);
    },
  );

  test(
    "instructions are linked globally and appended to the project once",
    () async {
      final globalFile = File(p.join(root.path, "CLAUDE.md"))
        ..writeAsStringSync("Global rules");
      final global = ImportedInstructions(
        sourcePath: globalFile.path,
        text: "Global rules",
      );
      final linked = await targets.linkInstructions(global);
      expect(linked.imported, isTrue);
      final store = app.container.read(linkedInstructionsStoreProvider);
      expect((await store.load()).files, contains(globalFile.path));
      final again = await targets.linkInstructions(global);
      expect(again.imported, isFalse);

      final dir = folder("proj");
      final project = await targets.projectFor(
        ImportedProject(folder: dir, name: "proj"),
        setFolder: false,
      );
      final projectInstructions = ImportedInstructions(
        sourcePath: p.join(dir, "CLAUDE.md"),
        text: "Project rules",
        projectFolder: dir,
      );
      final wrote = await targets.appendProjectInstructions(
        projectInstructions,
      );
      expect(wrote.imported, isTrue);
      final path = app.config.projectInstructionsFile(project: project.name);
      final text = File(path).readAsStringSync();
      expect(text, contains("Project rules"));
      expect(text, contains(projectInstructions.sourcePath));

      final twice = await targets.appendProjectInstructions(
        projectInstructions,
      );
      expect(twice.imported, isFalse);
      expect(File(path).readAsStringSync(), text);
    },
  );

  test("skills and agents install through the settings' own path", () async {
    final skill = await targets.addSkill(
      const ImportedSkill(
        name: "my-skill",
        description: "Does things",
        license: "MIT",
        compatibility: "needs x",
        allowedTools: "Read",
        body: "# my-skill\n\nDo it.",
        metadata: {"argument-hint": "x", "a: b": "v"},
        sourcePath: "/claude/skills/my-skill/SKILL.md",
      ),
    );
    expect(skill.imported, isTrue);
    final skillFiles = SkillFiles(app.config);
    expect(skillFiles.has("my-skill"), isTrue);
    expect((await skillFiles.own())["my-skill"], isEmpty);
    final md = File(
      p.join(
        app.config.promptsDir(CompletionKind.skill),
        "my-skill",
        "SKILL.md",
      ),
    ).readAsStringSync();
    expect(md, contains('license: "MIT"'));
    expect(md, contains('compatibility: "needs x"'));
    expect(md, contains('allowed-tools: "Read"'));
    expect(md, contains('"a: b": "v"'));

    final twice = await targets.addSkill(
      const ImportedSkill(
        name: "my-skill",
        description: "Does things",
        body: "Do it.",
        sourcePath: "/x",
      ),
    );
    expect(twice.imported, isFalse);

    final bad = await targets.addSkill(
      const ImportedSkill(
        name: "Bad Name",
        description: "x",
        body: "y",
        sourcePath: "/y",
      ),
    );
    expect(bad.imported, isFalse);

    final agent = await targets.addAgent(
      const ImportedAgent(
        name: "reviewer",
        description: "Reviews things",
        tools: {"Read", "Bash"},
        instructions: "Be strict.",
        sourcePath: "/claude/agents/reviewer.md",
      ),
    );
    expect(agent.imported, isTrue);
    final agentFiles = AgentFiles(app.config);
    expect(await agentFiles.own(), contains("reviewer"));
    final source = File(
      p.join(app.config.promptsDir(CompletionKind.agent), "reviewer.md"),
    ).readAsStringSync();
    expect(source, contains("Be strict."));
    expect(source, contains("Reviews things"));
    expect(source, contains("tools: read, bash"));

    final agentTwice = await targets.addAgent(
      const ImportedAgent(
        name: "reviewer",
        description: "Reviews things",
        instructions: "Be strict.",
        sourcePath: "/z",
      ),
    );
    expect(agentTwice.imported, isFalse);
  });

  test("MCP servers are added without values, keyed ones off", () async {
    final lists = app.container.read(mcpServerListsProvider);
    const at = AppAddress();

    final remote = await targets.addMcpServer(
      const ImportedMcpServer(
        name: "Docs Server",
        url: "https://docs.example/mcp",
        headers: ["Authorization"],
      ),
    );
    expect(remote.imported, isTrue);
    final added = lists.own(at).single;
    expect(added, isA<RemoteMcpServer>());
    expect(added.name, "docs-server");
    expect(added.enabled, isFalse);
    expect(added.note, contains("Authorization"));
    final asRemote = added as RemoteMcpServer;
    expect(asRemote.headers, ["Authorization"]);
    expect(asRemote.toJson().toString(), isNot(contains("super-secret")));

    final local = await targets.addMcpServer(
      const ImportedMcpServer(
        name: "local-tool",
        command: "node",
        arguments: ["server.js"],
        directory: "/work/app",
      ),
    );
    expect(local.imported, isTrue);
    final localServer = lists.own(at).last as LocalMcpServer;
    expect(localServer.enabled, isTrue);
    expect(localServer.arguments, ["server.js"]);
    expect(localServer.directory, "/work/app");

    // A different server of the same name gets a free one.
    final other = await targets.addMcpServer(
      const ImportedMcpServer(name: "local-tool", command: "node"),
    );
    expect(other.imported, isTrue);
    expect(lists.own(at).map((s) => s.name), contains("local-tool-2"));

    // The same one again is already there, under its suffixed name too.
    final duplicate = await targets.addMcpServer(
      const ImportedMcpServer(
        name: "local-tool",
        command: "node",
        arguments: ["server.js"],
        directory: "/work/app",
      ),
    );
    expect(duplicate.imported, isFalse);
    final suffixed = await targets.addMcpServer(
      const ImportedMcpServer(name: "local-tool", command: "node"),
    );
    expect(suffixed.imported, isFalse);
    expect(lists.own(at).map((s) => s.name), isNot(contains("local-tool-3")));

    // Enabling a server the user owns locally does not make it a new one.
    await lists.save(at, asRemote.withEnabled(true));
    final enabledAgain = await targets.addMcpServer(
      const ImportedMcpServer(
        name: "Docs Server",
        url: "https://docs.example/mcp",
        headers: ["Authorization"],
      ),
    );
    expect(enabledAgain.imported, isFalse);
    expect(lists.own(at).whereType<RemoteMcpServer>(), hasLength(1));

    final multi = await targets.addMcpServer(
      const ImportedMcpServer(
        name: "multi",
        url: "https://multi.example/mcp",
        headers: ["Authorization", "X-Api-Key"],
      ),
    );
    expect(multi.imported, isTrue);
    final reordered = await targets.addMcpServer(
      const ImportedMcpServer(
        name: "multi",
        url: "https://multi.example/mcp",
        headers: ["X-Api-Key", "Authorization"],
      ),
    );
    expect(reordered.imported, isFalse);

    final bad = await targets.addMcpServer(
      const ImportedMcpServer(name: "bad", url: "not a url"),
    );
    expect(bad.imported, isFalse);
  });

  test("a server inherited from the app's level is not added again", () async {
    final dir = folder("proj");
    final global = await targets.addMcpServer(
      const ImportedMcpServer(
        name: "shared",
        url: "https://shared.example/mcp",
      ),
    );
    expect(global.imported, isTrue);
    final project = await targets.projectFor(
      ImportedProject(folder: dir, name: "proj"),
      setFolder: false,
    );
    final scoped = await targets.addMcpServer(
      ImportedMcpServer(
        name: "shared",
        url: "https://shared.example/mcp",
        projectFolder: dir,
      ),
    );
    expect(scoped.imported, isFalse);
    final lists = app.container.read(mcpServerListsProvider);
    expect(
      lists.own(ProjectAddress(project.name)).any((s) => s.name == "shared"),
      isFalse,
    );
  });

  test("a project bound to the folder wins over a remembered one", () async {
    final dir = folder("proj");
    final repo = app.container.read(chatRepositoryProvider);
    await repo.createProject("Remembered");
    await repo.createProject("Bound");
    await app.container
        .read(projectSettingsProvider("Bound").notifier)
        .setProjectFolder(dir);
    final normalized = p.normalize(dir);
    final key = Platform.isMacOS || Platform.isWindows
        ? normalized.toLowerCase()
        : normalized;
    final store = app.container.read(importLedgerStoreProvider);
    await store.load();
    await store.recordProject(key, "Remembered");
    final outcome = await targets.projectFor(
      ImportedProject(folder: dir, name: "proj"),
      setFolder: false,
    );
    expect(outcome.name, "Bound");
  });
}
