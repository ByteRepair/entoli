import "package:path/path.dart" as p;

import "../../model/import/import_source.dart";
import "../../model/import/import_tool.dart";
import "../../model/import/import_types.dart";
import "import_files.dart";
import "import_roots.dart";
import "import_run.dart";
import "mcp_config.dart";

/// Antigravity CLI's own data, in `~/.gemini/antigravity-cli`: conversation
/// transcripts under `brain/<uuid>/.system_generated/logs/`, `history.jsonl`
/// for titles and workspaces, and MCP servers in `~/.gemini/config/` and a
/// workspace's `.agents/mcp_config.json`. Entoli's own isolated copy of the
/// CLI (`~/Library/Caches/entoli/antigravity-cli/`) is excluded, and the
/// IDE's `.pb`/`.db` conversations are not read in this version.
class AntigravityImportSource extends ImportSource {
  AntigravityImportSource(super.context, {ImportFiles? files})
    : files = files ?? ImportFiles(context.fs);

  final ImportFiles files;

  @override
  ImportTool get tool => ImportTool.antigravity;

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
    final root = roots.underHome(".gemini/antigravity-cli");
    final data = ImportData(tool: tool, root: root, issues: issues);
    if (root == null) return data;

    final history = <String, Map<String, Object?>>{};
    for (final line in await files.jsonl(
      p.join(root, "history.jsonl"),
      issues,
    )) {
      final id =
          line["conversationId"]?.toString() ??
          line["conversation_id"]?.toString();
      if (id != null && id.isNotEmpty) history[id] = line;
    }

    for (final conversation in files.dirsIn(p.join(root, "brain"))) {
      final id = p.basename(conversation.path);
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
      for (final record in await files.jsonl(transcript, issues)) {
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
        final at = importTimestampOf(step);
        if (source == "USER_EXPLICIT") {
          final text = _withoutRequestTags(raw);
          if (text.isEmpty) continue;
          messages.add(ImportedMessage(fromUser: true, text: text, at: at));
        } else if (source == "MODEL") {
          messages.add(ImportedMessage(fromUser: false, text: raw, at: at));
        }
      }
      if (messages.isEmpty) continue;

      final entry = history[id];
      final workspace = entry?["workspace"]?.toString();
      final display = entry?["display"]?.toString().trim() ?? "";
      data.conversations.add(
        ImportedConversation(
          sourceId: id,
          title: display.isNotEmpty ? display : importTitleOf(messages),
          messages: messages,
          projectFolder: workspace == null ? null : roots.allowed(workspace),
          createdAt: importTimestampOf(entry) ?? messages.first.at,
        ),
      );
    }

    final global = await files.json(
      p.join(context.home, ".gemini", "config", "mcp_config.json"),
      issues,
    );
    if (global is Map) addJsonMcpServers(global["mcpServers"], data);
    final folders = <String>{
      for (final conversation in data.conversations)
        ?conversation.projectFolder,
    };
    for (final folder in folders.toList()..sort()) {
      final config = await files.json(
        p.join(folder, ".agents", "mcp_config.json"),
        issues,
      );
      if (config is Map) addJsonMcpServers(config["mcpServers"], data);
    }

    return data;
  }

  /// The user's words as the CLI wrote them: its `<USER_REQUEST>` wrapper is
  /// the tool's, not the user's.
  static String _withoutRequestTags(String text) => text
      .replaceAll(RegExp(r"</?USER_REQUEST>", caseSensitive: false), "")
      .trim();
}
