import "package:file/file.dart";
import "package:path/path.dart" as p;

import "../../model/frontmatter.dart";
import "../../model/import/import_source.dart";
import "../../model/import/import_tool.dart";
import "../../model/import/import_types.dart";
import "import_files.dart";
import "import_roots.dart";
import "import_run.dart";

/// Claude Code's own data, in `~/.claude`: sessions as JSON-lines logs under
/// `projects/<encoded-cwd>/<session>.jsonl`, instructions in `CLAUDE.md` and
/// `.claude/`, skills and agents in `.claude/`, and MCP servers in
/// `~/.claude.json` and `.mcp.json`. Only the user's and the assistant's words,
/// the instruction files, skills, agents and MCP server definitions are read;
/// settings, permissions, environment and models are left alone.
class ClaudeImportSource extends ImportSource {
  ClaudeImportSource(super.context, {ImportFiles? files})
    : files = files ?? ImportFiles(context.fs);

  final ImportFiles files;

  @override
  ImportTool get tool => ImportTool.claude;

  @override
  Future<ImportScan> scan() async {
    final data = await _read();
    return ImportScan([ImportRun(context).scanOf(data)]);
  }

  @override
  Future<ImportReport> import(ImportSelection selection) async {
    final data = await _read();
    return ImportRun(context).import(data, selection);
  }

  Future<ImportData> _read() async {
    final issues = <String>[];
    final roots = ImportRoots(
      context.fs,
      context.home,
      excluded: context.excludedRoots,
    );
    final root = roots.underHome(".claude");
    final data = ImportData(tool: tool, root: root, issues: issues);
    if (root == null) return data;

    // Sessions: one log per session, one folder per working directory.
    for (final projectDir in files.dirsIn(p.join(root, "projects"))) {
      for (final log in files.filesIn(projectDir.path, suffix: ".jsonl")) {
        final conversation = await _conversationOf(
          log,
          projectDir,
          roots,
          issues,
        );
        if (conversation != null) data.conversations.add(conversation);
      }
    }

    final globalInstructions = p.join(root, "CLAUDE.md");
    if (await files.text(globalInstructions, issues: issues) case final text?
        when text.trim().isNotEmpty) {
      data.instructions.add(
        ImportedInstructions(sourcePath: globalInstructions, text: text),
      );
    }

    await _skillsIn(p.join(root, "skills"), data, issues);
    await _commandsIn(p.join(root, "commands"), data, issues);
    await _agentsIn(p.join(root, "agents"), data, issues);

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
        if (await files.text(path, issues: issues) case final text?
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
      )) {
        if (await files.text(rule.path, issues: issues) case final text?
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
      await _skillsIn(p.join(folder, ".claude", "skills"), data, issues);
      await _commandsIn(p.join(folder, ".claude", "commands"), data, issues);
      await _agentsIn(p.join(folder, ".claude", "agents"), data, issues);
      final projectMcp = p.join(folder, ".mcp.json");
      final projectConfig = await files.json(projectMcp, issues);
      if (projectConfig is Map) _mcpFrom(projectConfig["mcpServers"], data);
    }

    final shared = await files.json(
      p.join(context.home, ".claude.json"),
      issues,
    );
    if (shared is Map) {
      _mcpFrom(shared["mcpServers"], data);
      final projects = shared["projects"];
      if (projects is Map) {
        for (final entry in projects.values) {
          if (entry is Map) _mcpFrom(entry["mcpServers"], data);
        }
      }
    }

    return data;
  }

  Future<ImportedConversation?> _conversationOf(
    File log,
    Directory projectDir,
    ImportRoots roots,
    List<String> issues,
  ) async {
    final records = await files.jsonl(log.path, issues);
    if (records.isEmpty) return null;
    final ordered = _mainThread(records);
    final messages = <ImportedMessage>[];
    String? cwd;
    String? summary;
    String? model;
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
      final at = _timeOf(record);
      createdAt ??= at;
      if (type == "assistant" && record["message"] is Map) {
        final name = (record["message"] as Map)["model"];
        if (name is String && name.trim().isNotEmpty) model = name;
      }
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
      title: summary ?? _titleFrom(messages),
      messages: messages,
      projectFolder: folder,
      createdAt: createdAt,
      model: model,
    );
  }

  /// The session's main thread: the chain from the newest record back through
  /// `parentUuid` to its root. Other branches are not read, and neither is a
  /// sidechain, which is a sub-agent's conversation.
  List<Map<String, dynamic>> _mainThread(List<Map<String, dynamic>> records) {
    final byUuid = <String, Map<String, dynamic>>{};
    for (final record in records) {
      if (_skipped(record)) continue;
      final uuid = record["uuid"];
      if (uuid is String) byUuid[uuid] = record;
    }
    final ordered = <Map<String, dynamic>>[];
    final inTree = <String>{};
    if (byUuid.isNotEmpty) {
      final parents = <String>{};
      for (final record in byUuid.values) {
        final parent = record["parentUuid"];
        if (parent is String && byUuid.containsKey(parent)) parents.add(parent);
      }
      final leaves = [
        for (final record in byUuid.values)
          if (!parents.contains(record["uuid"])) record,
      ];
      var leaf = leaves.isNotEmpty ? leaves.last : byUuid.values.last;
      final chain = <Map<String, dynamic>>[];
      while (true) {
        final uuid = leaf["uuid"];
        if (uuid is! String || !inTree.add(uuid)) break;
        chain.add(leaf);
        final parent = leaf["parentUuid"];
        if (parent is! String || !byUuid.containsKey(parent)) break;
        leaf = byUuid[parent]!;
      }
      ordered.addAll(chain.reversed);
    }
    for (final record in records) {
      if (_skipped(record)) continue;
      final type = record["type"];
      if (type != "user" && type != "assistant") continue;
      final uuid = record["uuid"];
      if (uuid is String &&
          (inTree.contains(uuid) || byUuid.containsKey(uuid))) {
        continue;
      }
      ordered.add(record);
    }
    return ordered;
  }

  static bool _skipped(Map<String, dynamic> record) =>
      record["isSidechain"] == true || record["isMeta"] == true;

  static DateTime? _timeOf(Map<String, dynamic> record) {
    final raw = record["timestamp"];
    return raw is String ? DateTime.tryParse(raw)?.toLocal() : null;
  }

  /// The words in one record: a string content, or its `text` blocks. Thinking,
  /// tool calls and tool results are the tool's, not words to carry over.
  static String _textOf(Map<String, dynamic> record) {
    final message = record["message"];
    if (message is! Map) return "";
    final content = message["content"];
    if (content is String) return content;
    if (content is! List) return "";
    return [
      for (final block in content)
        if (block is Map && block["type"] == "text" && block["text"] is String)
          block["text"] as String,
    ].join("\n");
  }

  static String _titleFrom(List<ImportedMessage> messages) {
    for (final message in messages) {
      if (!message.fromUser) continue;
      final line = message.text
          .split("\n")
          .map((l) => l.replaceAll(RegExp(r"^[#>*\-\s]+"), "").trim())
          .firstWhere((l) => l.isNotEmpty, orElse: () => "");
      if (line.isEmpty) continue;
      return line.length > 80 ? line.substring(0, 80) : line;
    }
    return "Imported chat";
  }

  /// Claude names a project folder by its path with `/` written as `-`; only
  /// believed where a folder really is at the path that gives.
  static String _decodeFolder(String name) {
    if (!name.startsWith("-")) return name;
    return "/${name.substring(1).replaceAll("-", "/")}";
  }

  Future<void> _skillsIn(
    String dir,
    ImportData data,
    List<String> issues,
  ) async {
    for (final folder in files.dirsIn(dir)) {
      final path = p.join(folder.path, "SKILL.md");
      final text = await files.text(path, issues: issues);
      if (text == null) continue;
      _addSkill(text, path, p.basename(folder.path), data);
    }
  }

  Future<void> _commandsIn(
    String dir,
    ImportData data,
    List<String> issues,
  ) async {
    for (final file in files.filesIn(dir, suffix: ".md")) {
      final text = await files.text(file.path, issues: issues);
      if (text == null) continue;
      _addSkill(text, file.path, p.basenameWithoutExtension(file.path), data);
    }
  }

  void _addSkill(String text, String path, String folderName, ImportData data) {
    if (data.skills.any((s) => s.sourcePath == path)) return;
    final front = Frontmatter.parse(text);
    final metadata = <String, Object?>{
      ...front.metadata,
      for (final entry in front.scalars.entries)
        if (entry.key != "name" && entry.key != "description")
          entry.key: entry.value,
    };
    data.skills.add(
      ImportedSkill(
        name: front.name ?? folderName,
        description: front.description,
        body: front.body.isEmpty ? text.trim() : front.body,
        metadata: metadata,
        sourcePath: path,
      ),
    );
  }

  Future<void> _agentsIn(
    String dir,
    ImportData data,
    List<String> issues,
  ) async {
    for (final file in files.filesIn(dir, suffix: ".md")) {
      final text = await files.text(file.path, issues: issues);
      if (text == null) continue;
      if (data.agents.any((a) => a.sourcePath == file.path)) continue;
      final front = Frontmatter.parse(text);
      final body = front.body.isEmpty ? text.trim() : front.body;
      if (body.isEmpty) continue;
      data.agents.add(
        ImportedAgent(
          name: front.name ?? p.basenameWithoutExtension(file.path),
          description: front.description,
          instructions: body,
          sourcePath: file.path,
        ),
      );
    }
  }

  void _mcpFrom(Object? raw, ImportData data) {
    if (raw is! Map) return;
    for (final entry in raw.entries) {
      if (entry.key is! String) continue;
      final name = entry.key as String;
      final config = entry.value;
      if (config is! Map) continue;
      if (data.mcpServers.any((s) => s.name == name)) continue;
      final url = config["url"];
      final command = config["command"];
      final headers = _keysOf(config["headers"]);
      final environment = _keysOf(config["env"]);
      if (url is String && url.trim().isNotEmpty) {
        data.mcpServers.add(
          ImportedMcpServer(name: name, url: url.trim(), headers: headers),
        );
      } else if (command is String && command.trim().isNotEmpty) {
        final args = config["args"];
        data.mcpServers.add(
          ImportedMcpServer(
            name: name,
            command: command.trim(),
            arguments: [
              if (args is List)
                for (final arg in args)
                  if (arg is String) arg,
            ],
            environment: environment,
          ),
        );
      }
    }
  }

  static List<String> _keysOf(Object? map) => [
    if (map is Map)
      for (final key in map.keys)
        if (key is String) key,
  ];
}
