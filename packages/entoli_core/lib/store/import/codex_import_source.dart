import "package:file/file.dart";
import "package:path/path.dart" as p;

import "../../model/formatting.dart" show nonBlank;
import "../../model/import/import_data.dart";
import "../../model/import/import_source.dart";
import "../../model/import/import_tool.dart";
import "../../model/import/import_types.dart";
import "../../model/import/import_words.dart";
import "import_files.dart";
import "import_roots.dart";
import "mcp_config.dart";
import "mini_toml.dart";
import "prompt_files.dart";
import "read_only_sqlite.dart";

/// Codex's own data, in `~/.codex` (or `CODEX_HOME`): sessions as rollouts
/// under `sessions/` and `archived_sessions/` (plain and zstd-compressed),
/// thread titles in `state_5.sqlite`, instructions in `AGENTS.md`, skills in
/// `.agents/skills`, agents in `agents/*.toml`, and MCP servers in
/// `config.toml`. Reasoning, tool records and Codex's own settings are left
/// alone.
class CodexImportSource extends ImportSource {
  CodexImportSource(super.context)
    : sqlite = ReadOnlySqlite(context.fs, context.tempDir);

  final ReadOnlySqlite sqlite;

  @override
  ImportTool get tool => ImportTool.codex;

  @override
  Future<ImportData> read() async {
    final rootIssues = <String>[];
    final roots = ImportRoots.of(context, issues: rootIssues);
    final root = _root(roots, rootIssues);
    final data = ImportData(tool: tool, root: root);
    final chats = data.issuesOf(ImportKind.chats);
    if (root == null) {
      chats.addAll(rootIssues);
      return data;
    }
    final files = ImportFiles(context.fs);
    final prompts = PromptFiles(files);
    final agents = data.issuesOf(ImportKind.agents);
    final mcp = data.issuesOf(ImportKind.mcpServers);

    final threads = await _threadsOf(root, chats);

    final rollouts = [
      for (final dir in [
        p.join(root, "sessions"),
        p.join(root, "archived_sessions"),
      ])
        ...files.filesUnder(
          dir,
          suffixes: const {".jsonl", ".jsonl.zst"},
          issues: chats,
        ),
    ]..sort((a, b) => a.path.compareTo(b.path));
    final seenRollouts = <String>{};
    final seenFiles = <String>{};
    for (final file in rollouts) {
      final key = _rolloutKey(file.path);
      seenFiles.add(key);
      if (seenRollouts.contains(key)) continue;
      final conversation = await _conversationOf(
        files,
        file,
        roots,
        threads,
        chats,
      );
      if (conversation != null) {
        seenRollouts.add(key);
        data.conversations.add(conversation);
      }
    }
    final orphans = threads.byRollout.keys
        .where((key) => !seenFiles.contains(key))
        .length;
    if (orphans > 0) {
      chats.add("$orphans thread(s) have no session file on this machine");
    }

    await prompts.instructionsFile(p.join(root, "AGENTS.md"), data);

    // The user's skills live under `~/.agents`, beside Codex's own folder.
    final agentsHome = roots.underHome(".agents");
    if (agentsHome != null) {
      await prompts.skillsIn(p.join(agentsHome, "skills"), data);
    }
    await prompts.skillsIn(p.join(root, "skills"), data);
    await prompts.commandsIn(p.join(root, "prompts"), data);
    await _tomlAgentsIn(p.join(root, "agents"), data, agents, files);

    for (final folder in {...data.projectFolders}.toList()..sort()) {
      await prompts.instructionsFile(
        p.join(folder, "AGENTS.md"),
        data,
        projectFolder: folder,
      );
      await prompts.skillsIn(
        p.join(folder, ".agents", "skills"),
        data,
        projectFolder: folder,
      );
      await _tomlAgentsIn(
        p.join(folder, ".codex", "agents"),
        data,
        agents,
        files,
        projectFolder: folder,
      );
      final projectConfig = await _toml(
        p.join(folder, ".codex", "config.toml"),
        mcp,
        files,
      );
      addJsonMcpServers(
        projectConfig["mcp_servers"],
        data,
        projectFolder: folder,
      );
    }

    addJsonMcpServers(
      (await _toml(p.join(root, "config.toml"), mcp, files))["mcp_servers"],
      data,
    );

    chats.addAll(rootIssues);
    return data;
  }

  /// `CODEX_HOME` where it is set, else `~/.codex`. A `CODEX_HOME` that names
  /// a folder this run may not read is an issue, not a reason to read the
  /// user's default store instead.
  String? _root(ImportRoots roots, List<String> issues) {
    final relocates = context.env["CODEX_HOME"];
    if (relocates != null && relocates.trim().isNotEmpty) {
      final allowed = roots.allowed(relocates.trim());
      if (allowed == null) {
        issues.add("CODEX_HOME is not a folder this run can read");
      }
      return allowed;
    }
    return roots.underHome(".codex");
  }

  Future<_Threads> _threadsOf(String root, List<String> issues) async {
    final path = p.join(root, "state_5.sqlite");
    final db = await sqlite.open(path, issues: issues);
    if (db == null) return const _Threads();
    try {
      final tables = db.tables();
      if (tables == null) return const _Threads();
      final table = pickSqlName(tables, const ["threads"]);
      if (table == null) {
        issues.add("${p.basename(path)} has no threads table");
        return const _Threads();
      }
      final columns = db.columnsOf(table);
      if (columns == null) return const _Threads();
      final rows = db.rows(
        "SELECT ${sqlColumn(pickSqlName(columns, ["id"]), "id")}, "
        "${sqlColumn(pickSqlName(columns, ["rollout_path"]), "rollout_path")}, "
        "${sqlColumn(pickSqlName(columns, ["cwd"]), "cwd")}, "
        "${sqlColumn(pickSqlName(columns, ["title"]), "title")}, "
        "${sqlColumn(pickSqlName(columns, ["first_user_message"]), "first_user_message")} "
        'FROM "$table"',
      );
      final byRollout = <String, _Thread>{};
      final byId = <String, _Thread>{};
      String? text(Object? value) => value is String ? nonBlank(value) : null;
      for (final row in rows) {
        final thread = _Thread(
          id: text(row["id"]),
          title: switch (row["title"]) {
            final String title when title.trim().isNotEmpty => title.trim(),
            _ => switch (row["first_user_message"]) {
              final String message => _titleOfMessage(message),
              _ => null,
            },
          },
          cwd: text(row["cwd"]),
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
    ImportFiles files,
    File file,
    ImportRoots roots,
    _Threads threads,
    List<String> issues,
  ) async {
    final records = await files.jsonl(file.path, issues: issues);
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
        if (meta["id"] case final String value) id = nonBlank(value) ?? id;
        if (meta["cwd"] case final String value) cwd = nonBlank(value) ?? cwd;
        createdAt ??= importTimestampOf(meta);
        continue;
      }
      if (type == "response_item" &&
          payload is Map &&
          payload["type"] == "message") {
        final role = payload["role"];
        if (role != "user" && role != "assistant") continue;
        final fromUser = role == "user";
        final raw = importTextOf(
          payload["content"],
          blocks: const {"input_text", "output_text", "text"},
        );
        final text = fromUser ? withoutBlocks(raw, _context) : raw.trim();
        if (text.isEmpty) continue;
        messages.add(ImportedMessage(fromUser: fromUser, text: text, at: at));
      }
    }
    if (messages.isEmpty) return null;
    final thread =
        threads.byId[id] ?? threads.byRollout[_rolloutKey(file.path)];
    final folder = roots.projectFolder(cwd ?? thread?.cwd ?? "");
    return ImportedConversation(
      sourceId: id ?? thread?.id ?? _rolloutKey(file.path),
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

  /// Codex puts the folder, shell and instructions it runs under into user
  /// messages as tagged blocks; they are the harness's words, not the user's.
  static final _context = RegExp(
    r"<(environment_context|user_instructions)>[\s\S]*?</\1>",
    caseSensitive: false,
  );

  /// [message] as a title where it says anything once the harness's own
  /// blocks are off it; null where it was only those.
  static String? _titleOfMessage(String message) {
    final words = withoutBlocks(message, _context);
    return words.isEmpty ? null : nonBlank(titleOfText(words));
  }

  Future<Map<String, Object?>> _toml(
    String path,
    List<String> issues,
    ImportFiles files,
  ) async {
    final text = await files.text(path, issues: issues);
    if (text == null) return const {};
    try {
      return MiniToml.parse(text);
    } catch (e) {
      issues.add("could not read ${p.basename(path)}: $e");
      return const {};
    }
  }

  Future<void> _tomlAgentsIn(
    String dir,
    ImportData data,
    List<String> issues,
    ImportFiles files, {
    String? projectFolder,
  }) async {
    for (final file in files.filesIn(dir, suffix: ".toml", issues: issues)) {
      if (data.agents.any((a) => a.sourcePath == file.path)) continue;
      final parsed = await _toml(file.path, issues, files);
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
          projectFolder: projectFolder,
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
