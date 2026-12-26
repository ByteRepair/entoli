import "package:file/file.dart";
import "package:path/path.dart" as p;

import "../../model/formatting.dart" show nonBlank;
import "../../model/import/import_data.dart";
import "../../model/import/import_source.dart";
import "../../model/import/import_tool.dart";
import "../../model/import/import_types.dart";
import "import_files.dart";
import "import_roots.dart";
import "mcp_config.dart";
import "prompt_files.dart";

/// Claude Code's own data, in `~/.claude`: sessions as JSON-lines logs under
/// `projects/<encoded-cwd>/<session>.jsonl`, instructions in `CLAUDE.md` and
/// `.claude/`, skills and agents in `.claude/`, and MCP servers in
/// `~/.claude.json` and `.mcp.json`. Only the user's and the assistant's words,
/// the instruction files, skills, agents and MCP server definitions are read;
/// settings, permissions, environment and models are left alone.
class ClaudeImportSource extends ImportSource {
  ClaudeImportSource(super.context);

  @override
  ImportTool get tool => ImportTool.claude;

  @override
  Future<ImportData> read() async {
    final rootIssues = <String>[];
    final roots = ImportRoots.of(context, issues: rootIssues);
    final root = roots.underHome(".claude");
    final sharedPath = p.join(context.home, ".claude.json");
    final sharedReadable =
        roots.mayRead(sharedPath) && context.fs.file(sharedPath).existsSync();
    final data = ImportData(
      tool: tool,
      root: root ?? (sharedReadable ? sharedPath : null),
    );
    final chats = data.issuesOf(ImportKind.chats);
    if (root == null && !sharedReadable) {
      chats.addAll(rootIssues);
      return data;
    }
    final files = ImportFiles(context.fs);
    final prompts = PromptFiles(files);
    final instructions = data.issuesOf(ImportKind.instructions);
    final mcp = data.issuesOf(ImportKind.mcpServers);

    if (root != null) {
      // Sessions: one log per session, one folder per working directory.
      for (final projectDir in files.dirsIn(
        p.join(root, "projects"),
        issues: chats,
      )) {
        for (final log in files.filesIn(
          projectDir.path,
          suffix: ".jsonl",
          issues: chats,
        )) {
          final conversation = await _conversationOf(
            files,
            log,
            projectDir,
            roots,
            chats,
          );
          if (conversation != null) data.conversations.add(conversation);
        }
      }

      await prompts.instructionsFile(p.join(root, "CLAUDE.md"), data);

      await prompts.skillsIn(p.join(root, "skills"), data);
      await prompts.commandsIn(p.join(root, "commands"), data);
      await prompts.agentsIn(p.join(root, "agents"), data);
    }

    // `~/.claude.json` names projects whose sessions Claude may have cleaned
    // up; their folders are still projects, and a folder this run refuses must
    // not pass its MCP servers off as user-wide.
    final shared = sharedReadable
        ? await files.json(sharedPath, issues: mcp)
        : null;
    final sharedProjects = <String, Map>{};
    if (shared is Map) {
      addJsonMcpServers(shared["mcpServers"], data);
      final projects = shared["projects"];
      if (projects is Map) {
        for (final entry in projects.entries) {
          if (entry.key is! String || entry.value is! Map) continue;
          final folder = roots.projectFolder(entry.key as String);
          if (folder != null) {
            sharedProjects[folder] = entry.value as Map;
          }
        }
      }
    }

    final folders = <String>{
      for (final conversation in data.conversations)
        ?conversation.projectFolder,
      ...sharedProjects.keys,
    };
    for (final folder in folders.toList()..sort()) {
      for (final relative in const [
        "CLAUDE.md",
        ".claude/CLAUDE.md",
        "CLAUDE.local.md",
      ]) {
        await prompts.instructionsFile(
          p.join(folder, relative),
          data,
          projectFolder: folder,
        );
      }
      for (final rule in files.filesIn(
        p.join(folder, ".claude", "rules"),
        suffix: ".md",
        issues: instructions,
      )) {
        await prompts.instructionsFile(rule.path, data, projectFolder: folder);
      }
      await prompts.skillsIn(
        p.join(folder, ".claude", "skills"),
        data,
        projectFolder: folder,
      );
      await prompts.commandsIn(
        p.join(folder, ".claude", "commands"),
        data,
        projectFolder: folder,
      );
      await prompts.agentsIn(
        p.join(folder, ".claude", "agents"),
        data,
        projectFolder: folder,
      );
      final projectConfig = await files.json(
        p.join(folder, ".mcp.json"),
        issues: mcp,
      );
      if (projectConfig is Map) {
        addJsonMcpServers(
          projectConfig["mcpServers"],
          data,
          projectFolder: folder,
        );
      }
    }

    for (final MapEntry(key: folder, value: config) in sharedProjects.entries) {
      addJsonMcpServers(config["mcpServers"], data, projectFolder: folder);
    }

    chats.addAll(rootIssues);
    return data;
  }

  Future<ImportedConversation?> _conversationOf(
    ImportFiles files,
    File log,
    Directory projectDir,
    ImportRoots roots,
    List<String> issues,
  ) async {
    final records = await files.jsonl(log.path, issues: issues);
    if (records.isEmpty) return null;
    final ordered = _mainThread(records);
    final messages = <ImportedMessage>[];
    String? cwd;
    String? summary;
    String? custom;
    DateTime? createdAt;
    for (final record in records) {
      if (cwd == null && record["cwd"] is String) {
        cwd = nonBlank(record["cwd"] as String);
      }
      final type = record["type"];
      if (type == "summary" && record["summary"] is String) {
        summary = nonBlank(record["summary"] as String) ?? summary;
      }
      if (type == "custom-title" && record["customTitle"] is String) {
        custom = nonBlank(record["customTitle"] as String) ?? custom;
      }
    }
    for (final record in ordered) {
      final type = record["type"];
      final fromUser = type == "user";
      final at = importTimestampOf(record);
      createdAt ??= at;
      final raw = _textOf(record);
      final text = fromUser ? withoutBlocks(raw, _reminder) : raw.trim();
      if (text.isEmpty) continue;
      messages.add(ImportedMessage(fromUser: fromUser, text: text, at: at));
    }
    if (messages.isEmpty) return null;
    String? folder;
    if (cwd != null) folder = roots.projectFolder(cwd);
    folder ??= roots.projectFolder(_decodeFolder(p.basename(projectDir.path)));
    return ImportedConversation(
      sourceId: p.basenameWithoutExtension(log.path),
      title: custom ?? summary ?? importTitleOf(messages),
      messages: messages,
      projectFolder: folder,
      createdAt: createdAt,
    );
  }

  /// The session's main thread: the chain from the newest message back through
  /// `parentUuid` to its root, walking through the records in between (a
  /// `system` record or an `isMeta` one is a node, not a message). Other
  /// branches are not read, and neither is a sidechain, which is a sub-agent's
  /// conversation.
  List<Map<String, dynamic>> _mainThread(List<Map<String, dynamic>> records) {
    final all = <String, Map<String, dynamic>>{};
    for (final record in records) {
      final uuid = record["uuid"];
      if (uuid is String) all[uuid] = record;
    }
    final chain = <Map<String, dynamic>>[];
    final seen = <String>{};
    Map<String, dynamic>? at;
    for (final record in records.reversed) {
      if (_isMessage(record) && record["uuid"] is String) {
        at = record;
        break;
      }
    }
    while (at != null) {
      final uuid = at["uuid"];
      if (uuid is! String || !seen.add(uuid)) break;
      if (_isMessage(at)) chain.add(at);
      final parent = at["parentUuid"];
      at = parent is String ? all[parent] : null;
    }
    final ordered = chain.reversed.toList();
    // Records without a uuid are outside the tree: read them in file order.
    // Other branches have uuids and are not read.
    for (final record in records) {
      if (!_isMessage(record)) continue;
      if (record["uuid"] is String) continue;
      ordered.add(record);
    }
    return ordered;
  }

  static bool _isMessage(Map<String, dynamic> record) {
    if (record["isSidechain"] == true || record["isMeta"] == true) return false;
    final type = record["type"];
    return type == "user" || type == "assistant";
  }

  /// The words in one record: a string content, or its `text` blocks. Thinking,
  /// tool calls and tool results are the tool's, not words to carry over.
  static String _textOf(Map<String, dynamic> record) {
    final message = record["message"];
    if (message is! Map) return "";
    return importTextOf(message["content"], blocks: const {"text"});
  }

  /// Claude Code injects a `<system-reminder>` block into a user message for
  /// its own harness; it is not something the user said.
  static final _reminder = RegExp(
    r"<system-reminder>[\s\S]*?</system-reminder>",
    caseSensitive: false,
  );

  /// Claude names a project folder by its path with `/` written as `-`; only
  /// believed where a folder really is at the path that gives.
  static String _decodeFolder(String name) {
    if (!name.startsWith("-")) return name;
    return "/${name.substring(1).replaceAll("-", "/")}";
  }
}
