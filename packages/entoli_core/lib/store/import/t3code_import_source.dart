import "package:path/path.dart" as p;

import "../../model/import/import_data.dart";
import "../../model/import/import_source.dart";
import "../../model/import/import_tool.dart";
import "../../model/import/import_types.dart";
import "import_files.dart";
import "import_roots.dart";
import "mcp_config.dart";
import "read_only_sqlite.dart";

/// T3Code's own data, in `~/.t3/userdata`: MCP servers in `settings.json` and
/// threads in `state.sqlite` (V1) or `statev2.sqlite` (V2). The databases are
/// read through [ReadOnlySqlite], on a copy of an open database; a thread V2
/// marks as imported from a Claude or Codex session, or whose provider session
/// id the ledger already holds, is skipped so a session is not imported twice.
class T3CodeImportSource extends ImportSource {
  T3CodeImportSource(super.context)
    : sqlite = ReadOnlySqlite(context.fs, context.tempDir);

  final ReadOnlySqlite sqlite;

  @override
  ImportTool get tool => ImportTool.t3code;

  @override
  Future<ImportData> read() async {
    final rootIssues = <String>[];
    final roots = ImportRoots(
      context.fs,
      context.home,
      excluded: context.excludedRoots,
      issues: rootIssues,
    );
    var root = roots.underHome(".t3/userdata");
    if (root == null) {
      final t3 = roots.underHome(".t3");
      if (t3 != null &&
          context.fs.file(p.join(t3, "settings.json")).existsSync()) {
        root = t3;
      }
    }
    final data = ImportData(tool: tool, root: root);
    final chats = data.issuesOf(ImportKind.chats)..addAll(rootIssues);
    if (root == null) return data;
    final files = ImportFiles(context.fs);

    final mcp = data.issuesOf(ImportKind.mcpServers);
    final settings = await files.json(
      p.join(root, "settings.json"),
      issues: mcp,
    );
    if (settings is Map) addJsonMcpServers(settings["mcpServers"], data);

    // V1 first, V2 second: V2 copied V1 on first launch and its copy is the
    // one kept where both hold the same thread.
    final conversations = <String, ImportedConversation>{};
    await _readDatabase(
      p.join(root, "state.sqlite"),
      roots,
      conversations,
      chats,
      legacy: false,
    );
    await _readDatabase(
      p.join(root, "statev2.sqlite"),
      roots,
      conversations,
      chats,
      legacy: true,
    );
    data.conversations.addAll(conversations.values);

    return data;
  }

  Future<void> _readDatabase(
    String path,
    ImportRoots roots,
    Map<String, ImportedConversation> conversations,
    List<String> issues, {
    required bool legacy,
  }) async {
    final db = await sqlite.open(path, issues: issues);
    if (db == null) return;
    try {
      final tables = db.tables();
      if (tables == null) return;
      final threadsTable = pickSqlName(tables, const [
        "orchestration_v2_projection_threads",
        "projection_threads",
      ]);
      if (threadsTable == null) {
        issues.add("${p.basename(path)} has no threads table");
        return;
      }
      final tcols = db.columnsOf(threadsTable);
      if (tcols == null) return;
      final idCol = pickSqlName(tcols, const ["id", "thread_id", "threadid"]);
      if (idCol == null) {
        issues.add("$threadsTable has no id column");
        return;
      }

      // V2 keeps a thread's workspace on its project and its imported origin on
      // its provider thread; a thread row of its own has neither.
      final workspaces = _workspaceRootsOf(db, tables);
      final origins = _originsOf(db, tables, legacy: legacy);

      final rows = db.rows(
        "SELECT ${sqlColumn(idCol, "id")}, "
        "${sqlColumn(pickSqlName(tcols, const ["title", "name", "summary"]), "title")}, "
        "${sqlColumn(pickSqlName(tcols, const ["cwd", "workspace", "workspace_path", "project_path", "projectPath", "working_directory", "directory", "project"]), "cwd")}, "
        "${sqlColumn(pickSqlName(tcols, const ["project_id", "projectid"]), "project")}, "
        "${sqlColumn(pickSqlName(tcols, const ["provider_session_id", "external_session_id", "source_session_id", "session_id", "sessionId"]), "session")}, "
        "${sqlColumn(pickSqlName(tcols, const ["provider", "default_provider", "source", "harness", "agent"]), "provider")} "
        'FROM "$threadsTable"',
      );

      final messagesByThread = _messagesOf(db, tables, issues, path);

      for (final row in rows) {
        final id = row["id"]?.toString();
        if (id == null || id.isEmpty) continue;

        // Where the thread came from, where T3Code says it was imported from
        // Claude or Codex: the shared import path skips it while the ledger
        // holds that session, whichever tool ran first.
        var origin = origins[id];
        if (origin == null) {
          final provider = _toolOf(row["provider"]?.toString());
          final session = row["session"]?.toString();
          if (provider != null && session != null && session.isNotEmpty) {
            origin = _Origin(provider, session);
          }
        }

        final messages = <ImportedMessage>[];
        for (final message in messagesByThread[id] ?? const []) {
          final role = message["role"]?.toString().toLowerCase() ?? "";
          final fromUser = role.contains("user");
          final fromAssistant =
              role.contains("assistant") ||
              role.contains("model") ||
              role.contains("agent");
          if (!fromUser && !fromAssistant) continue;
          final text = importTextOf(message["text"]);
          if (text.trim().isEmpty) continue;
          messages.add(
            ImportedMessage(
              fromUser: fromUser,
              text: text,
              at: importInstant(message["time"]),
            ),
          );
        }
        if (messages.isEmpty) continue;
        final title = row["title"]?.toString().trim() ?? "";
        final cwd = row["cwd"]?.toString() ?? workspaces[row["project"]];
        conversations[id] = ImportedConversation(
          sourceId: id,
          title: title.isNotEmpty ? title : importTitleOf(messages),
          messages: messages,
          projectFolder: cwd == null ? null : roots.allowed(cwd),
          createdAt: messages.first.at,
          originTool: origin?.tool,
          originSession: origin?.session,
        );
      }
    } finally {
      db.close();
    }
  }

  /// The messages of every thread, by thread id: V1 keeps the text in a column
  /// of its own, V2 in `payload_json`'s `text`.
  Map<String, List<Map<String, Object?>>> _messagesOf(
    ReadOnlySqliteHandle db,
    Set<String> tables,
    List<String> issues,
    String path,
  ) {
    final messagesTable = pickSqlName(tables, const [
      "orchestration_v2_projection_messages",
      "orchestration_v2_projection_thread_messages",
      "orchestration_v2_thread_messages",
      "projection_thread_messages",
    ]);
    if (messagesTable == null) {
      issues.add("${p.basename(path)} has no messages table");
      return const {};
    }
    final mcols = db.columnsOf(messagesTable);
    if (mcols == null) return const {};
    final refCol = pickSqlName(mcols, const [
      "thread_id",
      "threadid",
      "thread",
      "threadId",
    ]);
    final textCol = pickSqlName(mcols, const [
      "text",
      "content",
      "body",
      "message",
    ]);
    final payload = textCol == null
        ? pickSqlName(mcols, const ["payload_json", "payload"])
        : null;
    if (refCol == null) {
      issues.add("$messagesTable has no thread column");
      return const {};
    }
    if (textCol == null && payload == null) {
      issues.add("$messagesTable has no text column");
      return const {};
    }
    final text = textCol != null
        ? sqlColumn(textCol, "text")
        : "CASE WHEN json_valid(\"$payload\") THEN json_extract(\"$payload\", '\$.text') END AS text";
    final order = pickSqlName(mcols, const [
      "created_at",
      "createdAt",
      "timestamp",
      "message_id",
      "id",
    ]);
    final rows = db.rows(
      "SELECT ${sqlColumn(refCol, "thread")}, "
      "${sqlColumn(pickSqlName(mcols, const ["role", "author", "sender"]), "role")}, "
      "$text, "
      "${sqlColumn(pickSqlName(mcols, const ["created_at", "createdAt", "timestamp", "time", "at"]), "time")} "
      'FROM "$messagesTable"'
      "${order == null ? "" : ' ORDER BY "$order"'}",
    );
    final byThread = <String, List<Map<String, Object?>>>{};
    for (final row in rows) {
      final ref = row["thread"]?.toString();
      if (ref == null) continue;
      byThread.putIfAbsent(ref, () => []).add(row);
    }
    return byThread;
  }

  /// Each project's workspace folder, by project id.
  Map<String, String> _workspaceRootsOf(
    ReadOnlySqliteHandle db,
    Set<String> tables,
  ) {
    final table = pickSqlName(tables, const [
      "projection_projects",
      "orchestration_v2_projection_projects",
    ]);
    if (table == null) return const {};
    final cols = db.columnsOf(table);
    if (cols == null) return const {};
    final idCol = pickSqlName(cols, const ["project_id", "id", "projectid"]);
    final rootCol = pickSqlName(cols, const [
      "workspace_root",
      "workspaceRoot",
      "root",
      "path",
      "cwd",
    ]);
    if (idCol == null || rootCol == null) return const {};
    final out = <String, String>{};
    for (final row in db.rows(
      'SELECT ${sqlColumn(idCol, "id")}, ${sqlColumn(rootCol, "root")} '
      'FROM "$table"',
    )) {
      final id = row["id"]?.toString();
      final root = row["root"]?.toString();
      if (id != null && root != null && root.isNotEmpty) out[id] = root;
    }
    return out;
  }

  /// Where T3Code says a thread came from a Claude or Codex session, by thread
  /// id. A provider thread names the provider's own session id as its native
  /// ref — a Codex rollout T3Code ran is in `~/.codex` too — so whichever
  /// source runs first imports it and the other skips its copy. V2's legacy
  /// import table names no session, so a thread it lists falls back to the
  /// provider session beside it.
  Map<String, _Origin> _originsOf(
    ReadOnlySqliteHandle db,
    Set<String> tables, {
    required bool legacy,
  }) {
    final out = <String, _Origin>{};
    if (legacy) out.addAll(_legacyOriginsOf(db, tables));
    final legacyThreads = legacy
        ? _legacyThreadsOf(db, tables)
        : const <String>{};
    final provider = pickSqlName(tables, const [
      "orchestration_v2_projection_provider_threads",
      "orchestration_v2_projection_provider_sessions",
      "projection_thread_sessions",
    ]);
    if (provider == null) return out;
    final cols = db.columnsOf(provider);
    if (cols == null) return out;
    final threadCol = pickSqlName(cols, const ["thread_id", "threadid"]);
    final providerCol = pickSqlName(cols, const [
      "provider",
      "provider_name",
      "driver",
    ]);
    final sessionCol = pickSqlName(cols, const [
      "provider_session_id",
      "session_id",
    ]);
    if (threadCol == null || providerCol == null) return out;
    final native = cols.contains("payload_json")
        ? "CASE WHEN json_valid(\"payload_json\") "
              "THEN json_extract(\"payload_json\", '\$.nativeThreadRef.nativeId') END"
        : "NULL";
    for (final row in db.rows(
      'SELECT ${sqlColumn(threadCol, "thread")}, ${sqlColumn(providerCol, "provider")}, '
      '${sqlColumn(sessionCol, "session")}, $native AS native FROM "$provider"',
    )) {
      final thread = row["thread"]?.toString();
      final tool = _toolOf(row["provider"]?.toString());
      if (thread == null || tool == null) continue;
      final handle = row["session"]?.toString() ?? "";
      final session = switch (row["native"]) {
        final String native when native.isNotEmpty => native,
        _ when legacyThreads.contains(thread) => handle,
        _ => "",
      };
      if (session.isEmpty) continue;
      out.putIfAbsent(thread, () => _Origin(tool, session));
    }
    return out;
  }

  /// The threads V2 records as imported from another tool, where the table
  /// carries only their ids.
  Set<String> _legacyThreadsOf(ReadOnlySqliteHandle db, Set<String> tables) {
    final table = pickSqlName(tables, const [
      "orchestration_v2_legacy_imports",
    ]);
    if (table == null) return const {};
    final cols = db.columnsOf(table);
    if (cols == null) return const {};
    final threadCol = pickSqlName(cols, const [
      "thread_id",
      "threadid",
      "thread",
      "id",
    ]);
    if (threadCol == null) return const {};
    return {
      for (final row in db.rows(
        'SELECT ${sqlColumn(threadCol, "thread")} FROM "$table"',
      ))
        if (row["thread"] case final String thread) thread,
    };
  }

  /// Origins a legacy-import table states outright: a thread id, the session
  /// and the tool it came from, where the schema carries them.
  Map<String, _Origin> _legacyOriginsOf(
    ReadOnlySqliteHandle db,
    Set<String> tables,
  ) {
    final table = pickSqlName(tables, const [
      "orchestration_v2_legacy_imports",
    ]);
    if (table == null) return const {};
    final cols = db.columnsOf(table);
    if (cols == null) return const {};
    final threadCol = pickSqlName(cols, const [
      "thread_id",
      "threadid",
      "thread",
      "id",
    ]);
    final sessionCol = pickSqlName(cols, const [
      "session_id",
      "sessionid",
      "source_session_id",
      "external_session_id",
      "external_id",
    ]);
    final sourceCol = pickSqlName(cols, const [
      "source",
      "provider",
      "tool",
      "harness",
      "kind",
    ]);
    if (threadCol == null || sessionCol == null || sourceCol == null) {
      return const {};
    }
    final out = <String, _Origin>{};
    for (final row in db.rows(
      'SELECT ${sqlColumn(threadCol, "thread")}, ${sqlColumn(sessionCol, "session")}, '
      '${sqlColumn(sourceCol, "source")} FROM "$table"',
    )) {
      final thread = row["thread"]?.toString();
      final session = row["session"]?.toString();
      final tool = _toolOf(row["source"]?.toString());
      if (thread == null || session == null || session.isEmpty) continue;
      if (tool == null) continue;
      out[thread] = _Origin(tool, session);
    }
    return out;
  }

  /// The tool a provider or source name stands for; null where it is T3Code's
  /// own or not one Entoli imports from.
  static ImportTool? _toolOf(String? raw) {
    final value = raw?.toLowerCase() ?? "";
    if (value.contains("claude") || value.contains("anthropic")) {
      return ImportTool.claude;
    }
    if (value.contains("codex") ||
        value.contains("chatgpt") ||
        value.contains("openai")) {
      return ImportTool.codex;
    }
    return null;
  }
}

class _Origin {
  const _Origin(this.tool, this.session);

  final ImportTool tool;
  final String session;
}
