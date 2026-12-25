import "package:file/file.dart";
import "package:path/path.dart" as p;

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
    final roots = ImportRoots(
      context.fs,
      context.home,
      excluded: context.excludedRoots,
      issues: rootIssues,
    );
    final root = roots.underHome(".claude");
    final data = ImportData(tool: tool, root: root);
    final chats = data.issuesOf(ImportKind.chats)..addAll(rootIssues);
    if (root == null) return data;
    final files = ImportFiles(context.fs);
    final prompts = PromptFiles(files);
    final instructions = data.issuesOf(ImportKind.instructions);
    final mcp = data.issuesOf(ImportKind.mcpServers);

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

    final globalInstructions = p.join(root, "CLAUDE.md");
    if (await files.text(globalInstructions, issues: instructions)
        case final text? when text.trim().isNotEmpty) {
      data.instructions.add(
        ImportedInstructions(sourcePath: globalInstructions, text: text),
      );
    }

    await prompts.skillsIn(p.join(root, "skills"), data);
    await prompts.commandsIn(p.join(root, "commands"), data);
    await prompts.agentsIn(p.join(root, "agents"), data);

    final folders = <String>{
      for (final conversation in data.conversations)
        ?conversation.projectFolder,
    };
    for (final folder in folders.toList()..sort()) {
      for (final relative in const [
        "CLAUDE.md",
        ".claude/CLAUDE.md",
        "CLAUDE.local.md",
      ]) {
        final path = p.join(folder, relative);
        if (await files.text(path, issues: instructions) case final text?
            when text.trim().isNotEmpty) {
          data.instructions.add(
            ImportedInstructions(
              sourcePath: path,
              text: text,
              projectFolder: folder,
            ),
          );
        }
      }
      for (final rule in files.filesIn(
        p.join(folder, ".claude", "rules"),
        suffix: ".md",
        issues: instructions,
      )) {
        if (await files.text(rule.path, issues: instructions) case final text?
            when text.trim().isNotEmpty) {
          data.instructions.add(
            ImportedInstructions(
              sourcePath: rule.path,
              text: text,
              projectFolder: folder,
            ),
          );
        }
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

    final sharedPath = p.join(context.home, ".claude.json");
    final shared = roots.mayRead(sharedPath)
        ? await files.json(sharedPath, issues: mcp)
        : null;
    if (shared is Map) {
      addJsonMcpServers(shared["mcpServers"], data);
      final projects = shared["projects"];
      if (projects is Map) {
        for (final entry in projects.entries) {
          if (entry.value case final Map config) {
            final folder = entry.key is String
                ? roots.allowed(entry.key as String)
                : null;
            addJsonMcpServers(
              config["mcpServers"],
              data,
              projectFolder: folder,
            );
          }
        }
      }
    }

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
    DateTime? createdAt;
    for (final record in records) {
      if (cwd == null && record["cwd"] is String) {
        final value = record["cwd"] as String;
        if (value.trim().isNotEmpty) cwd = value;
      }
      if (record["type"] == "summary" &&
          record["summary"] is String &&
          (record["summary"] as String).trim().isNotEmpty) {
        summary = record["summary"] as String;
      }
    }
    for (final record in ordered) {
      final type = record["type"];
      final at = importTimestampOf(record);
      createdAt ??= at;
      final text = _textOf(record);
      if (text.trim().isEmpty) continue;
      messages.add(
        ImportedMessage(fromUser: type == "user", text: text, at: at),
      );
    }
    if (messages.isEmpty) return null;
    String? folder;
    if (cwd != null) folder = roots.allowed(cwd);
    folder ??= roots.allowed(_decodeFolder(p.basename(projectDir.path)));
    return ImportedConversation(
      sourceId: p.basenameWithoutExtension(log.path),
      title: summary ?? importTitleOf(messages),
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
    final ordered = <Map<String, dynamic>>[];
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
      if (_isMessage(at)) ordered.add(at);
      final parent = at["parentUuid"];
      at = parent is String ? all[parent] : null;
    }
    final chain = ordered.reversed.toList();
    ordered
      ..clear()
      ..addAll(chain);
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

  /// Claude names a project folder by its path with `/` written as `-`; only
  /// believed where a folder really is at the path that gives.
  static String _decodeFolder(String name) {
    if (!name.startsWith("-")) return name;
    return "/${name.substring(1).replaceAll("-", "/")}";
  }
}
