import "package:path/path.dart" as p;

import "../../model/import/import_source.dart";
import "../../model/import/import_tool.dart";
import "../../model/import/import_types.dart";
import "import_files.dart";
import "import_roots.dart";
import "import_run.dart";
import "mcp_config.dart";
import "read_only_sqlite.dart";

/// T3Code's own data, in `~/.t3/userdata`: MCP servers in `settings.json` and
/// threads in `state.sqlite` (V1) or `statev2.sqlite` (V2). The databases are
/// read through [ReadOnlySqlite], on a copy of an open database; a thread V2
/// marks as imported from a Claude or Codex session, or whose provider session
/// id the ledger already holds, is skipped so a session is not imported twice.
class T3CodeImportSource extends ImportSource {
  T3CodeImportSource(super.context, {ImportFiles? files})
    : files = files ?? ImportFiles(context.fs),
      sqlite = ReadOnlySqlite(context.fs, context.tempDir);

  final ImportFiles files;
  final ReadOnlySqlite sqlite;

  @override
  ImportTool get tool => ImportTool.t3code;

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
    var root = roots.underHome(".t3/userdata");
    if (root == null) {
      final t3 = roots.underHome(".t3");
      if (t3 != null &&
          context.fs.file(p.join(t3, "settings.json")).existsSync()) {
        root = t3;
      }
    }
    final data = ImportData(tool: tool, root: root, issues: issues);
    if (root == null) return data;

    final settings = await files.json(p.join(root, "settings.json"), issues);
    if (settings is Map) addJsonMcpServers(settings["mcpServers"], data);

    final seen = <String>{};
    // V1 first, V2 second: V2 copied V1 on first launch, and reading both
    // would otherwise import every thread twice.
    await _readDatabase(
      p.join(root, "state.sqlite"),
      roots,
      data,
      issues,
      seen,
      legacy: const {},
    );
    final legacy = await _legacyImports(p.join(root, "statev2.sqlite"), issues);
    await _readDatabase(
      p.join(root, "statev2.sqlite"),
      roots,
      data,
      issues,
      seen,
      legacy: legacy,
    );

    return data;
  }

  Future<void> _readDatabase(
    String path,
    ImportRoots roots,
    ImportData data,
    List<String> issues,
    Set<String> seen, {
    required Map<String, _LegacyImport> legacy,
  }) async {
    final db = await sqlite.open(path, issues: issues);
    if (db == null) return;
    try {
      final tables = db.tables();
      final threadsTable = _firstTable(tables, const [
        "orchestration_v2_projection_threads",
        "projection_threads",
      ]);
      if (threadsTable == null) {
        issues.add("${p.basename(path)} has no threads table");
        return;
      }
      final messagesTable = _firstTable(tables, const [
        "orchestration_v2_projection_thread_messages",
        "orchestration_v2_thread_messages",
        "projection_thread_messages",
      ]);

      final tcols = db.columnsOf(threadsTable);
      final idCol = _pick(tcols, const ["id", "thread_id", "threadid"]);
      if (idCol == null) {
        issues.add("$threadsTable has no id column");
        return;
      }
      final rows = db.rows(
        "SELECT ${_as(idCol, "id")}, "
        "${_as(_pick(tcols, const ["title", "name", "summary"]), "title")}, "
        "${_as(_pick(tcols, const ["cwd", "workspace", "workspace_path", "project_path", "projectPath", "working_directory", "directory", "project"]), "cwd")}, "
        "${_as(_pick(tcols, const ["provider_session_id", "external_session_id", "source_session_id", "session_id", "sessionId"]), "session")}, "
        "${_as(_pick(tcols, const ["provider", "source", "harness", "agent"]), "provider")} "
        'FROM "$threadsTable"',
      );

      final messagesByThread = <String, List<Map<String, Object?>>>{};
      if (messagesTable != null) {
        final mcols = db.columnsOf(messagesTable);
        final refCol = _pick(mcols, const [
          "thread_id",
          "threadid",
          "thread",
          "threadId",
        ]);
        final textCol = _pick(mcols, const [
          "text",
          "content",
          "body",
          "message",
        ]);
        if (refCol != null && textCol != null) {
          final order = _pick(mcols, const [
            "created_at",
            "createdAt",
            "timestamp",
            "message_id",
            "id",
          ]);
          final mrows = db.rows(
            "SELECT ${_as(refCol, "thread")}, "
            "${_as(_pick(mcols, const ["role", "author", "sender"]), "role")}, "
            "${_as(textCol, "text")}, "
            "${_as(_pick(mcols, const ["created_at", "createdAt", "timestamp", "time", "at"]), "time")} "
            'FROM "$messagesTable"'
            "${order == null ? "" : ' ORDER BY "$order"'}",
          );
          for (final row in mrows) {
            final ref = row["thread"]?.toString();
            if (ref == null) continue;
            messagesByThread.putIfAbsent(ref, () => []).add(row);
          }
        }
      }

      for (final row in rows) {
        final id = row["id"]?.toString();
        if (id == null || id.isEmpty || !seen.add(id)) continue;

        // A thread imported into T3Code from Claude or Codex.
        final source = legacy[id];
        if (source != null && context.ledger.has(source.tool, source.session)) {
          continue;
        }
        // A thread that names the provider session it came from.
        final provider = _toolOf(row["provider"]?.toString());
        final session = row["session"]?.toString();
        if (provider != null &&
            session != null &&
            session.isNotEmpty &&
            context.ledger.has(provider, session)) {
          continue;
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
        final cwd = row["cwd"]?.toString();
        data.conversations.add(
          ImportedConversation(
            sourceId: id,
            title: title.isNotEmpty ? title : importTitleOf(messages),
            messages: messages,
            projectFolder: cwd == null ? null : roots.allowed(cwd),
            createdAt: messages.first.at,
          ),
        );
      }
    } finally {
      db.close();
    }
  }

  Future<Map<String, _LegacyImport>> _legacyImports(
    String path,
    List<String> issues,
  ) async {
    final db = await sqlite.open(path, issues: issues);
    if (db == null) return const {};
    try {
      final table = _firstTable(db.tables(), const [
        "orchestration_v2_legacy_imports",
      ]);
      if (table == null) return const {};
      final cols = db.columnsOf(table);
      final threadCol = _pick(cols, const ["thread_id", "threadid", "thread"]);
      final sessionCol = _pick(cols, const [
        "session_id",
        "sessionid",
        "source_session_id",
        "external_session_id",
        "external_id",
      ]);
      final sourceCol = _pick(cols, const [
        "source",
        "provider",
        "tool",
        "harness",
        "kind",
      ]);
      if (threadCol == null || sessionCol == null) return const {};
      final rows = db.rows(
        "SELECT ${_as(threadCol, "thread")}, ${_as(sessionCol, "session")}"
        "${sourceCol == null ? "" : ", ${_as(sourceCol, "source")}"} "
        'FROM "$table"',
      );
      final out = <String, _LegacyImport>{};
      for (final row in rows) {
        final thread = row["thread"]?.toString();
        final session = row["session"]?.toString();
        if (thread == null || session == null || session.isEmpty) continue;
        final tool = _toolOf(row["source"]?.toString());
        if (tool == null) continue;
        out[thread] = _LegacyImport(tool, session);
      }
      return out;
    } finally {
      db.close();
    }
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

  static String? _firstTable(Set<String> tables, List<String> candidates) {
    final lower = {for (final t in tables) t.toLowerCase(): t};
    for (final candidate in candidates) {
      final found = lower[candidate.toLowerCase()];
      if (found != null) return found;
    }
    return null;
  }

  static String? _pick(Set<String> columns, List<String> names) {
    final lower = {for (final c in columns) c.toLowerCase(): c};
    for (final name in names) {
      final found = lower[name.toLowerCase()];
      if (found != null) return found;
    }
    return null;
  }

  static String _as(String? column, String alias) =>
      column == null ? "NULL AS $alias" : '"$column" AS $alias';
}

class _LegacyImport {
  const _LegacyImport(this.tool, this.session);

  final ImportTool tool;
  final String session;
}
