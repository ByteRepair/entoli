import "import_tool.dart";

/// One thing already imported: when, and the chat it became where it became one.
class ImportedEntry {
  const ImportedEntry({required this.at, this.chat});

  final DateTime at;
  final String? chat;

  Map<String, Object?> toJson() => {
    "at": at.toUtc().toIso8601String(),
    if (chat != null) "chat": chat,
  };

  static ImportedEntry? fromJson(Object? json) {
    if (json is! Map) return null;
    final raw = json["at"];
    if (raw is! String) return null;
    final at = DateTime.tryParse(raw);
    if (at == null) return null;
    final chat = json["chat"];
    return ImportedEntry(at: at, chat: chat is String ? chat : null);
  }
}

/// What this machine has already imported, so a second run skips it. One
/// device's, one per `<tool>:<the tool's own session id>` — stored at
/// `<dataDir>/imports.json`, which a backup leaves behind. Beside the entries
/// it keeps the project each imported source folder landed in, so a project
/// made without a `projectFolder` is found again on the next run.
class ImportLedger {
  const ImportLedger([this.entries = const {}, this.projects = const {}]);

  final Map<String, ImportedEntry> entries;

  /// Source folder (normalised) to the project it was imported into.
  final Map<String, String> projects;

  static const _projectsKey = "projects";

  static String keyOf(ImportTool tool, String sourceId) =>
      "${tool.name}:$sourceId";

  bool has(ImportTool tool, String sourceId) =>
      entries.containsKey(keyOf(tool, sourceId));

  ImportLedger record(ImportTool tool, String sourceId, {String? chat}) =>
      ImportLedger({
        ...entries,
        keyOf(tool, sourceId): ImportedEntry(at: DateTime.now(), chat: chat),
      }, projects);

  String? projectAt(String folder) => projects[folder];

  ImportLedger recordProject(String folder, String name) =>
      ImportLedger(entries, {...projects, folder: name});

  factory ImportLedger.fromJson(Object? json) {
    if (json is! Map) return const ImportLedger();
    final entries = <String, ImportedEntry>{};
    final projects = <String, String>{};
    for (final MapEntry(:key, :value) in json.entries) {
      if (key is! String) continue;
      if (key == _projectsKey) {
        if (value is Map) {
          for (final MapEntry(:key, :value) in value.entries) {
            if (key is String && value is String) projects[key] = value;
          }
        }
        continue;
      }
      if (ImportedEntry.fromJson(value) case final entry?) entries[key] = entry;
    }
    return ImportLedger(entries, projects);
  }

  Map<String, Object?> toJson() => {
    for (final MapEntry(:key, :value) in entries.entries) key: value.toJson(),
    if (projects.isNotEmpty) _projectsKey: projects,
  };
}

/// Where the ledger is kept. A source asks [has] before taking a conversation
/// and [record]s it once it is written, so a run that stops halfway leaves
/// only what it finished marked.
abstract class ImportLedgerPort {
  bool has(ImportTool tool, String sourceId);

  Future<void> record(ImportTool tool, String sourceId, {String? chat});

  /// The project an earlier run put [folder] in, if any.
  String? projectAt(String folder);

  Future<void> recordProject(String folder, String name);
}
