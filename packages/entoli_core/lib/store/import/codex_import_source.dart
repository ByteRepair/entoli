import "package:file/file.dart";
import "package:path/path.dart" as p;

import "../../model/frontmatter.dart";
import "../../model/import/import_source.dart";
import "../../model/import/import_tool.dart";
import "../../model/import/import_types.dart";
import "import_files.dart";
import "import_roots.dart";
import "import_run.dart";
import "mcp_config.dart";
import "mini_toml.dart";
import "read_only_sqlite.dart";

/// Codex's own data, in `~/.codex` (or `CODEX_HOME`): sessions as rollouts
/// under `sessions/` and `archived_sessions/` (plain and zstd-compressed),
/// thread titles in `state_5.sqlite`, instructions in `AGENTS.md`, skills in
/// `.agents/skills`, agents in `agents/*.toml`, and MCP servers in
/// `config.toml`. Reasoning, tool records and Codex's own settings are left
/// alone.
class CodexImportSource extends ImportSource {
  CodexImportSource(super.context, {ImportFiles? files})
    : files = files ?? ImportFiles(context.fs),
      sqlite = ReadOnlySqlite(context.fs, context.tempDir);

  final ImportFiles files;
  final ReadOnlySqlite sqlite;

  @override
  ImportTool get tool => ImportTool.codex;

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
    final root = _root(roots);
    final data = ImportData(tool: tool, root: root, issues: issues);
    if (root == null) return data;

    final threads = await _threadsOf(root, issues);

    final rollouts = [
      ...files.filesUnder(p.join(root, "sessions"), suffix: ".jsonl"),
      ...files.filesUnder(p.join(root, "sessions"), suffix: ".jsonl.zst"),
      ...files.filesUnder(p.join(root, "archived_sessions"), suffix: ".jsonl"),
      ...files.filesUnder(
        p.join(root, "archived_sessions"),
        suffix: ".jsonl.zst",
      ),
    ];
    final seenFiles = <String>{};
    final seenRollouts = <String>{};
    for (final file in rollouts) {
      final key = _rolloutKey(file.path);
      if (!seenFiles.add(key)) continue;
      seenRollouts.add(key);
      final conversation = await _conversationOf(file, roots, threads, issues);
      if (conversation != null) data.conversations.add(conversation);
    }
    final orphans = threads.byRollout.keys
        .where((key) => !seenRollouts.contains(key))
        .length;
    if (orphans > 0) {
      issues.add("$orphans thread(s) have no session file on this machine");
    }

    final globalInstructions = p.join(root, "AGENTS.md");
    if (await files.text(globalInstructions, issues: issues) case final text?
        when text.trim().isNotEmpty) {
      data.instructions.add(
        ImportedInstructions(sourcePath: globalInstructions, text: text),
      );
    }

    await _skillsIn(p.join(context.home, ".agents", "skills"), data, issues);
    await _skillsIn(p.join(root, "skills"), data, issues);
    await _commandsIn(p.join(root, "prompts"), data, issues);
    await _agentsIn(p.join(root, "agents"), data, issues);

    final folders = <String>{
      for (final conversation in data.conversations)
        ?conversation.projectFolder,
    };
    for (final folder in folders.toList()..sort()) {
      final path = p.join(folder, "AGENTS.md");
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
      await _skillsIn(p.join(folder, ".agents", "skills"), data, issues);
      await _agentsIn(p.join(folder, ".codex", "agents"), data, issues);
      addJsonMcpServers(
        (await _toml(
          p.join(folder, ".codex", "config.toml"),
          issues,
        ))["mcp_servers"],
        data,
      );
    }

    addJsonMcpServers(
      (await _toml(p.join(root, "config.toml"), issues))["mcp_servers"],
      data,
    );

    return data;
  }

  String? _root(ImportRoots roots) {
    final relocates = context.env["CODEX_HOME"];
    if (relocates != null && relocates.trim().isNotEmpty) {
      final allowed = roots.allowed(relocates);
      if (allowed != null) return allowed;
    }
    return roots.underHome(".codex");
  }

  Future<_Threads> _threadsOf(String root, List<String> issues) async {
    final db = await sqlite.open(
      p.join(root, "state_5.sqlite"),
      issues: issues,
    );
    if (db == null) return const _Threads();
    try {
      if (!db.tables().contains("threads")) return const _Threads();
      final columns = db.columnsOf("threads");
      String column(String name) => columns.contains(name) ? name : "NULL";
      final rows = db.rows(
        "SELECT ${column("id")} AS id, "
        "${column("rollout_path")} AS rollout_path, "
        "${column("cwd")} AS cwd, ${column("title")} AS title, "
        "${column("first_user_message")} AS first_user_message "
        "FROM threads",
      );
      final byRollout = <String, _Thread>{};
      final byId = <String, _Thread>{};
      for (final row in rows) {
        final thread = _Thread(
          id: row["id"] is String ? row["id"] as String : null,
          title: switch (row["title"]) {
            final String title when title.trim().isNotEmpty => title.trim(),
            _ => switch (row["first_user_message"]) {
              final String message when message.trim().isNotEmpty =>
                importTitleOf([ImportedMessage(fromUser: true, text: message)]),
              _ => null,
            },
          },
          cwd: row["cwd"] is String ? row["cwd"] as String : null,
        );
        final rollout = row["rollout_path"];
        if (rollout is String && rollout.trim().isNotEmpty) {
          byRollout[_rolloutKey(rollout)] = thread;
        }
        if (thread.id case final id?) byId[id] = thread;
      }
      return _Threads(byRollout: byRollout, byId: byId);
    } finally {
      db.close();
    }
  }

  Future<ImportedConversation?> _conversationOf(
    File file,
    ImportRoots roots,
    _Threads threads,
    List<String> issues,
  ) async {
    final records = await files.jsonl(file.path, issues);
    if (records.isEmpty) return null;
    String? id;
    String? cwd;
    DateTime? createdAt;
    final messages = <ImportedMessage>[];
    for (final record in records) {
      final payload = record["payload"];
      final type = record["type"];
      final payloadType = payload is Map ? payload["type"] : null;
      final at = importTimestampOf(record);
      createdAt ??= at;
      if (type == "session_meta" || payloadType == "session_meta") {
        final meta = payload is Map ? payload : record;
        if (meta["id"] is String) id = meta["id"] as String;
        if (meta["cwd"] is String) cwd = meta["cwd"] as String;
        createdAt ??= importTimestampOf(meta);
        continue;
      }
      if (type == "response_item" &&
          payload is Map &&
          payload["type"] == "message") {
        final role = payload["role"];
        if (role != "user" && role != "assistant") continue;
        final text = _messageText(payload["content"]);
        if (text.trim().isEmpty) continue;
        messages.add(
          ImportedMessage(fromUser: role == "user", text: text, at: at),
        );
      }
    }
    if (messages.isEmpty) return null;
    final thread =
        threads.byId[id] ?? threads.byRollout[_rolloutKey(file.path)];
    final folder = roots.allowed(cwd ?? thread?.cwd ?? "");
    return ImportedConversation(
      sourceId: id ?? _rolloutKey(file.path),
      title: thread?.title ?? importTitleOf(messages),
      messages: messages,
      projectFolder: folder,
      createdAt: createdAt,
    );
  }

  static String _rolloutKey(String path) {
    final name = p.basename(path);
    return name.endsWith(".zst") ? name.substring(0, name.length - 4) : name;
  }

  /// The words in a Codex message's content list: its `input_text`,
  /// `output_text` and `text` entries.
  static String _messageText(Object? content) {
    if (content is String) return content;
    if (content is! List) return "";
    return [
      for (final block in content)
        if (block is Map &&
            block["text"] is String &&
            const {"input_text", "output_text", "text"}.contains(block["type"]))
          block["text"] as String,
    ].join("\n");
  }

  Future<Map<String, Object?>> _toml(String path, List<String> issues) async {
    final text = await files.text(path, issues: issues);
    if (text == null) return const {};
    try {
      return MiniToml.parse(text);
    } catch (e) {
      issues.add("could not read ${p.basename(path)}: $e");
      return const {};
    }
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
    for (final file in files.filesIn(dir, suffix: ".toml")) {
      if (data.agents.any((a) => a.sourcePath == file.path)) continue;
      final parsed = await _toml(file.path, issues);
      final instructions = parsed["developer_instructions"];
      if (instructions is! String || instructions.trim().isEmpty) continue;
      final name = parsed["name"];
      final description = parsed["description"];
      data.agents.add(
        ImportedAgent(
          name: name is String && name.trim().isNotEmpty
              ? name.trim()
              : p.basenameWithoutExtension(file.path),
          description: description is String ? description.trim() : null,
          instructions: instructions.trim(),
          sourcePath: file.path,
        ),
      );
    }
  }
}

class _Thread {
  const _Thread({this.id, this.title, this.cwd});

  final String? id;
  final String? title;
  final String? cwd;
}

class _Threads {
  const _Threads({this.byRollout = const {}, this.byId = const {}});

  final Map<String, _Thread> byRollout;
  final Map<String, _Thread> byId;
}
