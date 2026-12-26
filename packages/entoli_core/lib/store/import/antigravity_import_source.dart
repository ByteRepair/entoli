import "dart:convert";

import "package:path/path.dart" as p;

import "../../model/formatting.dart" show nonBlank;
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
    final roots = ImportRoots.of(context, issues: rootIssues);
    // The app's store first, then the CLI's; a machine may have both.
    final found = <String>[
      for (final relative in const [
        ".gemini/antigravity",
        ".gemini/antigravity-cli",
      ])
        ?roots.underHome(relative),
    ];
    final configHome = roots.underHome(".gemini/config");
    final configPath = configHome == null
        ? null
        : p.join(configHome, "mcp_config.json");
    final hasConfig =
        configPath != null &&
        roots.mayRead(configPath) &&
        context.fs.file(configPath).existsSync();
    final data = ImportData(
      tool: tool,
      root: found.firstOrNull ?? (hasConfig ? configHome : null),
    );
    final chats = data.issuesOf(ImportKind.chats);
    if (found.isEmpty && !hasConfig) {
      chats.addAll(rootIssues);
      return data;
    }
    final files = ImportFiles(context.fs);
    final mcp = data.issuesOf(ImportKind.mcpServers);
    final seen = <String>{};

    for (final root in found) {
      await _readRoot(root, files, roots, data, seen);
    }

    if (hasConfig) {
      final global = await files.json(configPath, issues: mcp);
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

    chats.addAll(rootIssues);
    return data;
  }

  Future<void> _readRoot(
    String root,
    ImportFiles files,
    ImportRoots roots,
    ImportData data,
    Set<String> seen,
  ) async {
    final chats = data.issuesOf(ImportKind.chats);
    final conversations = files.dirsIn(p.join(root, "brain"), issues: chats);
    if (conversations.isEmpty) return;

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
    final summaries = await _summariesOf(root, chats);

    for (final conversation in conversations) {
      final id = p.basename(conversation.path);
      if (seen.contains(id)) continue;
      final logs = p.join(conversation.path, ".system_generated", "logs");
      var messages = <ImportedMessage>[];
      for (final name in const ["transcript_full.jsonl", "transcript.jsonl"]) {
        final path = p.join(logs, name);
        if (!context.fs.file(path).existsSync()) continue;
        messages = await _messagesOf(path, files, chats);
        if (messages.isNotEmpty) break;
      }
      if (messages.isEmpty) continue;
      // Only a conversation this root could read claims the id, so a bare
      // folder in the app's store cannot shadow the CLI's copy of it.
      if (!seen.add(id)) continue;

      final entry = history[id];
      final summary = summaries[id];
      final title =
          summary?.title ??
          nonBlank(entry?["display"]?.toString() ?? "") ??
          await _annotationTitle(root, id, files, chats);
      final workspace = entry?["workspace"]?.toString();
      DateTime? createdAt = importTimestampOf(entry);
      if (createdAt == null) {
        for (final message in messages) {
          if (message.at case final at?) {
            createdAt = at;
            break;
          }
        }
      }
      data.conversations.add(
        ImportedConversation(
          sourceId: id,
          title: title ?? importTitleOf(messages),
          messages: messages,
          projectFolder:
              _workspaceOf(summary?.workspace, roots) ??
              _workspaceOf(workspace, roots),
          createdAt: createdAt,
        ),
      );
    }
  }

  /// The user's and the model's words from one transcript file.
  Future<List<ImportedMessage>> _messagesOf(
    String transcript,
    ImportFiles files,
    List<String> chats,
  ) async {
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
    return messages;
  }

  /// `conversation_summaries.db`'s `conversation_summaries`: the name the app
  /// shows a conversation by, and the workspace it ran in.
  Future<Map<String, _Summary>> _summariesOf(
    String root,
    List<String> issues,
  ) async {
    final db = await sqlite.open(
      p.join(root, "conversation_summaries.db"),
      issues: issues,
      name: "${p.basename(root)}/conversation_summaries.db",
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
        out[id] = _Summary(
          nonBlank(row["title"]?.toString() ?? ""),
          row["workspace"]?.toString(),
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
    final raw = await files.text(
      p.join(root, "annotations", "$id.pbtxt"),
      issues: issues,
    );
    if (raw == null) return null;
    return nonBlank(_unescape(_annotation.firstMatch(raw)?.group(1) ?? ""));
  }

  /// A pbtxt string's escapes as their characters.
  static String _unescape(String text) {
    final out = StringBuffer();
    for (var i = 0; i < text.length; i++) {
      final c = text[i];
      if (c != "\\" || i + 1 >= text.length) {
        out.write(c);
        continue;
      }
      i++;
      final e = text[i];
      switch (e) {
        case "a":
          out.write("\x07");
        case "b":
          out.write("\b");
        case "f":
          out.write("\f");
        case "n":
          out.write("\n");
        case "r":
          out.write("\r");
        case "t":
          out.write("\t");
        case "v":
          out.write("\v");
        case "?":
          out.write("?");
        case '"':
          out.write('"');
        case "'":
          out.write("'");
        case "\\":
          out.write("\\");
        case "x":
        case "X":
          final (code, next) = _digits(text, i + 1, 2, radix: 16);
          if (code != null) {
            out.writeCharCode(code);
            i = next;
          } else {
            out.write("\\$e");
          }
        case "u":
          final (code, next) = _digits(text, i + 1, 4, min: 4, radix: 16);
          if (code != null) {
            out.writeCharCode(code);
            i = next;
          } else {
            out.write("\\$e");
          }
        case "U":
          final (code, next) = _digits(text, i + 1, 8, min: 8, radix: 16);
          if (code != null && code <= 0x10FFFF) {
            out.writeCharCode(code);
            i = next;
          } else {
            out.write("\\$e");
          }
        default:
          if (_isDigit(e, radix: 8)) {
            final (code, next) = _digits(text, i, 3, radix: 8);
            if (code != null) {
              out.writeCharCode(code);
              i = next;
              break;
            }
          }
          out.write("\\$e");
      }
    }
    return out.toString();
  }

  static (int?, int) _digits(
    String text,
    int start,
    int max, {
    int min = 1,
    required int radix,
  }) {
    var end = start;
    while (end < text.length &&
        end - start < max &&
        _isDigit(text[end], radix: radix)) {
      end++;
    }
    if (end - start < min) return (null, start);
    return (int.tryParse(text.substring(start, end), radix: radix), end - 1);
  }

  static bool _isDigit(String c, {required int radix}) {
    final code = c.codeUnitAt(0);
    final digit = code >= 48 && code <= 57;
    final lower = code >= 97 && code <= 102;
    final upper = code >= 65 && code <= 70;
    if (radix == 16) return digit || lower || upper;
    return code >= 48 && code <= 55;
  }

  /// The first workspace folder of a conversation that this run may read,
  /// from the JSON array of `file://` URIs the summaries database keeps.
  static String? _workspaceOf(String? raw, ImportRoots roots) {
    if (raw == null || raw.trim().isEmpty) return null;
    Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      decoded = raw;
    }
    for (final value in decoded is List ? decoded : [decoded]) {
      if (value is! String) continue;
      final path = _pathOf(value);
      if (path == null) continue;
      final allowed = roots.projectFolder(path);
      if (allowed != null) return allowed;
    }
    return null;
  }

  /// [value] as a folder on this machine: a `file://` URI without a host, or
  /// a plain path. Null for anything else — `file://server/…` names no path
  /// here.
  static String? _pathOf(String value) {
    if (value.trim().isEmpty) return null;
    final uri = Uri.tryParse(value);
    if (uri != null && uri.isScheme("file")) {
      if (uri.host.isNotEmpty) return null;
      try {
        return uri.toFilePath();
      } on UnsupportedError {
        return null;
      }
    }
    return p.isAbsolute(value) ? value : null;
  }

  static final _annotation = RegExp(r'title:\s*"((?:[^"\\]|\\.)*)"');

  static final _request = RegExp(
    r"<USER_REQUEST>([\s\S]*?)</USER_REQUEST>",
    caseSensitive: false,
  );

  static final _metadata = RegExp(
    r"<(ADDITIONAL_METADATA|USER_SETTINGS_CHANGE)>[\s\S]*?</\1>",
    caseSensitive: false,
  );

  static final _tags = RegExp(
    r"</?(USER_REQUEST|ADDITIONAL_METADATA|USER_SETTINGS_CHANGE)>",
    caseSensitive: false,
  );

  /// The user's words as the CLI wrote them: its `<USER_REQUEST>` wrapper and
  /// the metadata steps beside it are the tool's, not the user's.
  static String _userText(String text) {
    final requests = _request.allMatches(text);
    final body = requests.isEmpty
        ? text
        : requests.map((match) => match.group(1)!.trim()).join("\n\n");
    return withoutBlocks(body, _metadata).replaceAll(_tags, "").trim();
  }
}

class _Summary {
  const _Summary(this.title, this.workspace);

  final String? title;

  /// The raw `workspace_uris` value, decoded only for a conversation that is
  /// kept.
  final String? workspace;
}
