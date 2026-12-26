import "import_tool.dart";
import "import_types.dart";
import "import_words.dart";

/// What one source read: the items it found and the lines about what it could
/// not read. The source fills it; the base class turns it into a [ToolScan]
/// and writes it one kind at a time.
class ImportData {
  ImportData({required this.tool, required this.root});

  final ImportTool tool;

  /// Where the tool keeps its data; null where it is not installed.
  final String? root;
  final List<ImportedConversation> conversations = [];
  final List<ImportedInstructions> instructions = [];
  final List<ImportedSkill> skills = [];
  final List<ImportedAgent> agents = [];
  final List<ImportedMcpServer> mcpServers = [];

  /// What could not be read, by kind: a kind with a line here arrived
  /// incomplete.
  final Map<ImportKind, List<String>> _issues = {};

  /// The list [kind]'s read failures go in.
  List<String> issuesOf(ImportKind kind) => _issues.putIfAbsent(kind, () => []);

  /// Every line about what could not be read.
  List<String> get allIssues => [for (final lines in _issues.values) ...lines];

  /// Every project folder the items name.
  Iterable<String> get projectFolders sync* {
    for (final kind in ImportKind.values) {
      yield* _foldersOf(kind);
    }
  }

  /// The distinct project folders the conversations and project-scoped items
  /// name, as projects to merge into or make.
  List<ImportedProject> get projects => _projectsOf(projectFolders);

  /// The projects [kind] needs: only its own items' folders, and only those
  /// picked in the review.
  List<ImportedProject> projectsFor(ImportKind kind, ImportChoice choice) =>
      _projectsOf(_foldersOf(kind), keep: choice.includesFolder);

  static List<ImportedProject> _projectsOf(
    Iterable<String> folders, {
    bool Function(String folder)? keep,
  }) => [
    for (final folder in {...folders}.toList()..sort())
      if (keep?.call(folder) ?? true) ImportedProject.of(folder),
  ];

  Iterable<String> _foldersOf(ImportKind kind) sync* {
    final Iterable<ProjectScoped> items = switch (kind) {
      ImportKind.chats => conversations,
      ImportKind.instructions => instructions,
      ImportKind.skills => skills,
      ImportKind.agents => agents,
      ImportKind.mcpServers => mcpServers,
    };
    for (final item in items) {
      if (item.projectFolder case final folder?) yield folder;
    }
  }
}

/// A conversation's title where the tool gave none: its first user line,
/// trimmed of markdown and cut to 80 characters.
String importTitleOf(List<ImportedMessage> messages) {
  for (final message in messages) {
    if (!message.fromUser) continue;
    final line = titleOfText(message.text);
    if (line.isNotEmpty) return line;
  }
  return "Imported chat";
}

/// A timestamp from a tool's log: an ISO string, or seconds, milliseconds,
/// microseconds or nanoseconds since the epoch.
DateTime? importInstant(Object? raw) {
  if (raw == null) return null;
  if (raw is num) {
    if (!raw.isFinite) return null;
    final n = raw.toInt();
    if (n <= 0) return null;
    try {
      final ms = switch (n) {
        >= 100000000000000000 => n ~/ 1000000,
        >= 100000000000000 => n ~/ 1000,
        > 100000000000 => n,
        _ => n * 1000,
      };
      return DateTime.fromMillisecondsSinceEpoch(ms).toLocal();
    } catch (_) {
      // Out of DateTime's range: a malformed timestamp is not one this chat
      // can be dated by.
      return null;
    }
  }
  if (raw is String) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final n = int.tryParse(trimmed);
    if (n != null) return importInstant(n);
    return DateTime.tryParse(trimmed)?.toLocal();
  }
  return null;
}

/// [record]'s own timestamp field, where it has one.
DateTime? importTimestampOf(Object? record) =>
    record is Map ? importInstant(record["timestamp"]) : importInstant(record);

/// The words in a content value: a string, or a list of text blocks. [blocks]
/// is which block `type`s count as text; the default is any block that holds
/// one.
String importTextOf(Object? raw, {Set<String>? blocks}) {
  if (raw is String) return raw;
  if (raw is List) {
    return [
      for (final block in raw)
        if (block is String)
          block
        else if (block is Map &&
            block["text"] is String &&
            (blocks == null || blocks.contains(block["type"])))
          block["text"] as String,
    ].join("\n");
  }
  if (raw is Map && raw["text"] is String) return raw["text"] as String;
  return "";
}

/// [text] with the harness blocks [block] matches removed and the ends
/// trimmed: a wrapper a tool puts round its own words in a user message, which
/// are not the user's.
String withoutBlocks(String text, RegExp block) =>
    text.replaceAll(block, "").trim();
