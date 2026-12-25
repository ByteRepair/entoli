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
      readLegacy: false,
    );
    await _readDatabase(
      p.join(root, "statev2.sqlite"),
      roots,
      conversations,
      chats,
      readLegacy: true,
    );
    data.conversations.addAll(conversations.values);

    return data;
  }

  Future<void> _readDatabase(
    String path,
    ImportRoots roots,
    Map<String, ImportedConversation> conversations,
    List<String> issues, {
    required bool readLegacy,
  }) async {
    final db = await sqlite.open(path, issues: issues);
    if (db == null) return;
    try {
      final tables = db.tables();
      final legacy = readLegacy ? _legacyImportsOf(db, issues) : const {};
      final threadsTable = _pick(tables, const [
        "orchestration_v2_projection_threads",
        "projection_threads",
      ]);
      if (threadsTable == null) {
        issues.add("${p.basename(path)} has no threads table");
        return;
      }
      final messagesTable = _pick(tables, const [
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
      if (messagesTable == null) {
        issues.add("${p.basename(path)} has no messages table");
      } else {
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
        if (refCol == null) {
          issues.add("$messagesTable has no thread column");
        } else if (textCol == null) {
          issues.add("$messagesTable has no text column");
        } else {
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
        if (id == null || id.isEmpty) continue;

        // Where the thread came from, where T3Code says it was imported from
        // Claude or Codex: the shared import path skips it while the ledger
        // holds that session, whichever tool ran first.
        var originTool = legacy[id]?.tool;
        var originSession = legacy[id]?.session;
        final provider = _toolOf(row["provider"]?.toString());
        final session = row["session"]?.toString();
        if (originTool == null &&
            provider != null &&
            session != null &&
            session.isNotEmpty) {
          originTool = provider;
          originSession = session;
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
        conversations[id] = ImportedConversation(
          sourceId: id,
          title: title.isNotEmpty ? title : importTitleOf(messages),
          messages: messages,
          projectFolder: cwd == null ? null : roots.allowed(cwd),
          createdAt: messages.first.at,
          originTool: originTool,
          originSession: originSession,
        );
      }
    } finally {
      db.close();
    }
  }

  /// V2's table of threads it imported from another tool: thread id to the
  /// session it came from, where that session is one Entoli imports.
  Map<String, _LegacyImport> _legacyImportsOf(
    ReadOnlySqliteHandle db,
    List<String> issues,
  ) {
    final table = _pick(db.tables(), const ["orchestration_v2_legacy_imports"]);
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
    if (threadCol == null || sessionCol == null) {
      issues.add("$table has no thread or session column");
      return const {};
    }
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

  /// The first of [candidates] (a table or column name) that [names] holds,
  /// matched without regard to case.
  static String? _pick(Set<String> names, List<String> candidates) {
    final lower = {for (final name in names) name.toLowerCase(): name};
    for (final candidate in candidates) {
      final found = lower[candidate.toLowerCase()];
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
