import "dart:convert";

import "package:path/path.dart" as p;

import "../../model/import/import_data.dart";
import "../../model/import/import_source.dart";
import "../../model/import/import_tool.dart";
import "../../model/import/import_types.dart";
import "import_files.dart";
import "import_roots.dart";
import "mcp_config.dart";
import "read_only_sqlite.dart";

/// Antigravity's own data: the app keeps it in `~/.gemini/antigravity` and the
/// CLI in `~/.gemini/antigravity-cli`, both with conversation transcripts
/// under `brain/<uuid>/.system_generated/logs/` and titles and workspaces in
/// `conversation_summaries.db`. MCP servers are in `~/.gemini/config/` and a
/// workspace's `.agents/mcp_config.json`. Entoli's own isolated copy of the
/// CLI (`~/Library/Caches/entoli/antigravity-cli/`) is excluded, and the
/// IDE's `.pb`/`.db` conversations are not read in this version.
class AntigravityImportSource extends ImportSource {
  AntigravityImportSource(super.context)
    : sqlite = ReadOnlySqlite(context.fs, context.tempDir);

  final ReadOnlySqlite sqlite;

  @override
  ImportTool get tool => ImportTool.antigravity;

  @override
  Future<ImportData> read() async {
    final rootIssues = <String>[];
    final roots = ImportRoots(
      context.fs,
      context.home,
      excluded: context.excludedRoots,
      issues: rootIssues,
    );
    // The app's store first, then the CLI's; a machine may have both.
    final found = <String>[
      for (final relative in const [
        ".gemini/antigravity",
        ".gemini/antigravity-cli",
      ])
        ?roots.underHome(relative),
    ];
    final data = ImportData(tool: tool, root: found.firstOrNull);
    final chats = data.issuesOf(ImportKind.chats)..addAll(rootIssues);
    if (found.isEmpty) return data;
    final files = ImportFiles(context.fs);
    final mcp = data.issuesOf(ImportKind.mcpServers);
    final seen = <String>{};

    for (final root in found) {
      await _readRoot(root, files, roots, chats, data, seen);
    }

    final configHome = roots.underHome(".gemini/config");
    if (configHome != null) {
      final global = await files.json(
        p.join(configHome, "mcp_config.json"),
        issues: mcp,
      );
      if (global is Map) addJsonMcpServers(global["mcpServers"], data);
    }
    for (final folder in {...data.projectFolders}.toList()..sort()) {
      final config = await files.json(
        p.join(folder, ".agents", "mcp_config.json"),
        issues: mcp,
      );
      if (config is Map) {
        addJsonMcpServers(config["mcpServers"], data, projectFolder: folder);
      }
    }

    return data;
  }

  Future<void> _readRoot(
    String root,
    ImportFiles files,
    ImportRoots roots,
    List<String> chats,
    ImportData data,
    Set<String> seen,
  ) async {
    final history = <String, Map<String, Object?>>{};
    for (final line in await files.jsonl(
      p.join(root, "history.jsonl"),
      issues: chats,
    )) {
      final id =
          line["conversationId"]?.toString() ??
          line["conversation_id"]?.toString();
      if (id != null && id.isNotEmpty) history[id] = line;
    }
    final summaries = await _summariesOf(root, chats, roots);

    for (final conversation in files.dirsIn(
      p.join(root, "brain"),
      issues: chats,
    )) {
      final id = p.basename(conversation.path);
      if (!seen.add(id)) continue;
      final logs = p.join(conversation.path, ".system_generated", "logs");
      String? transcript;
      for (final name in const ["transcript_full.jsonl", "transcript.jsonl"]) {
        final path = p.join(logs, name);
        if (context.fs.file(path).existsSync()) {
          transcript = path;
          break;
        }
      }
      if (transcript == null) continue;

      final messages = <ImportedMessage>[];
      for (final record in await files.jsonl(transcript, issues: chats)) {
        final step = record["step"] is Map
            ? Map<String, Object?>.from(record["step"] as Map)
            : record;
        final source = step["source"]?.toString().toUpperCase() ?? "";
        final type = step["type"]?.toString().toLowerCase() ?? "";
        // A tool result, or an answer that was only a tool call, is the
        // tool's and not words to carry over.
        if (type.contains("tool")) continue;
        final raw = importTextOf(step["content"]);
        if (raw.trim().isEmpty) continue;
        final at = importInstant(step["created_at"]) ?? importTimestampOf(step);
        if (source == "USER_EXPLICIT") {
          final text = _userText(raw);
          if (text.isEmpty) continue;
          messages.add(ImportedMessage(fromUser: true, text: text, at: at));
        } else if (source == "MODEL") {
          messages.add(ImportedMessage(fromUser: false, text: raw, at: at));
        }
      }
      if (messages.isEmpty) continue;

      final entry = history[id];
      final summary = summaries[id];
      final display = entry?["display"]?.toString().trim() ?? "";
      final title = display.isNotEmpty
          ? display
          : (summary?.title ?? await _annotationTitle(root, id, files, chats));
      final workspace = entry?["workspace"]?.toString();
      data.conversations.add(
        ImportedConversation(
          sourceId: id,
          title: title != null && title.isNotEmpty
              ? title
              : importTitleOf(messages),
          messages: messages,
          projectFolder:
              summary?.workspace ??
              (workspace == null ? null : roots.allowed(workspace)),
          createdAt: importTimestampOf(entry) ?? messages.first.at,
        ),
      );
    }
  }

  /// `conversation_summaries.db`'s `conversation_summaries`: the name the app
  /// shows a conversation by, and the workspace it ran in.
  Future<Map<String, _Summary>> _summariesOf(
    String root,
    List<String> issues,
    ImportRoots roots,
  ) async {
    final db = await sqlite.open(
      p.join(root, "conversation_summaries.db"),
      issues: issues,
    );
    if (db == null) return const {};
    try {
      final tables = db.tables();
      if (tables == null) return const {};
      final table = pickSqlName(tables, const ["conversation_summaries"]);
      if (table == null) return const {};
      final cols = db.columnsOf(table);
      if (cols == null) return const {};
      final idCol = pickSqlName(cols, const [
        "conversation_id",
        "conversationid",
        "id",
      ]);
      if (idCol == null) return const {};
      final out = <String, _Summary>{};
      for (final row in db.rows(
        "SELECT ${sqlColumn(idCol, "id")}, "
        "${sqlColumn(pickSqlName(cols, const ["title", "name"]), "title")}, "
        "${sqlColumn(pickSqlName(cols, const ["workspace_uris", "workspace"]), "workspace")} "
        'FROM "$table"',
      )) {
        final id = row["id"]?.toString();
        if (id == null || id.isEmpty) continue;
        final title = row["title"]?.toString().trim();
        out[id] = _Summary(
          title == null || title.isEmpty ? null : title,
          _workspaceOf(row["workspace"], roots),
        );
      }
      return out;
    } finally {
      db.close();
    }
  }

  /// A conversation's title where the summaries database has none: the app
  /// keeps `title:"…"` in `annotations/<id>.pbtxt`.
  Future<String?> _annotationTitle(
    String root,
    String id,
    ImportFiles files,
    List<String> issues,
  ) async {
    final path = p.join(root, "annotations", "$id.pbtxt");
    if (!context.fs.file(path).existsSync()) return null;
    final raw = await files.text(path, issues: issues);
    if (raw == null) return null;
    final match = RegExp(r'title:\s*"((?:[^"\\]|\\.)*)"').firstMatch(raw);
    final title = match?.group(1)?.trim();
    return title == null || title.isEmpty ? null : title;
  }

  /// The first workspace folder of a conversation that this run may read,
  /// from the JSON array of `file://` URIs the summaries database keeps.
  static String? _workspaceOf(Object? raw, ImportRoots roots) {
    if (raw is! String || raw.trim().isEmpty) return null;
    Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      decoded = raw;
    }
    for (final value in decoded is List ? decoded : [decoded]) {
      if (value is! String || value.trim().isEmpty) continue;
      final uri = Uri.tryParse(value);
      final String path;
      if (uri != null && uri.isScheme("file")) {
        path = uri.toFilePath();
      } else if (value.startsWith("/")) {
        path = value;
      } else {
        continue;
      }
      final allowed = roots.allowed(path);
      if (allowed != null) return allowed;
    }
    return null;
  }

  /// The user's words as the CLI wrote them: its `<USER_REQUEST>` wrapper and
  /// the metadata steps beside it are the tool's, not the user's.
  static String _userText(String text) {
    final request = RegExp(
      r"<USER_REQUEST>([\s\S]*?)</USER_REQUEST>",
    ).firstMatch(text);
    final body = request?.group(1) ?? text;
    return body
        .replaceAll(
          RegExp(r"<(ADDITIONAL_METADATA|USER_SETTINGS_CHANGE)>[\s\S]*?</\1>"),
          "",
        )
        .replaceAll(
          RegExp(
            r"</?(USER_REQUEST|ADDITIONAL_METADATA|USER_SETTINGS_CHANGE)>",
          ),
          "",
        )
        .trim();
  }
}

class _Summary {
  const _Summary(this.title, this.workspace);

  final String? title;
  final String? workspace;
}
