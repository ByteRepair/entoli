import "import_context.dart";
import "import_data.dart";
import "import_run.dart";
import "import_tool.dart";
import "import_types.dart";

/// The base of every import source, and the interface the UI drives: one
/// child per tool, put into the page's list, which draws a card for each from
/// [tool], scans with [scan] and imports the kinds one at a time. A child only
/// reads the tool's files ([read]); the writes, the counts and the split by
/// kind are this class's over [ImportRun]. Shared machinery is not inherited
/// from here — it is composed in through [context]'s collaborators.
abstract class ImportSource {
  ImportSource(this.context);

  final ImportContext context;

  /// Which tool this source reads, and the mark its card wears.
  ImportTool get tool;

  /// Reads what the tool holds on this machine. Each failure the source can
  /// carry on from is a line against the kind it belongs to, in
  /// [ImportData.issuesOf], never a throw.
  Future<ImportData> read();

  /// The one read of this source: the scan's, then the run's. Caching the
  /// future rather than its value makes two callers share one read, and keeps
  /// a read that threw failing the same way for the kinds that follow.
  Future<ImportData>? _reading;

  Future<ImportData> _data() => _reading ??= read();

  /// Drops what was read, so the next run reads the machine again. A run
  /// calls it once it is done with this source.
  void forget() => _reading = null;

  /// What this source would import, without writing anything. Reads afresh,
  /// and leaves nothing behind where the read throws so a run tries again.
  Future<ImportScan> scan() async {
    forget();
    try {
      final data = await _data();
      return ImportScan([ImportRun(context).scanOf(data)]);
    } catch (_) {
      forget();
      rethrow;
    }
  }

  /// The chats this source found, where the review asked for them.
  Future<KindReport> importChats(ImportSelection selection) => _import(
    ImportKind.chats,
    selection,
    (run, data) => run.importChats(data, selection),
  );

  /// The instruction files this source found, where the review asked for them.
  Future<KindReport> importInstructions(ImportSelection selection) => _import(
    ImportKind.instructions,
    selection,
    (run, data) => run.importInstructions(data, selection),
  );

  /// The skills this source found, where the review asked for them.
  Future<KindReport> importSkills(ImportSelection selection) => _import(
    ImportKind.skills,
    selection,
    (run, data) => run.importSkills(data, selection),
  );

  /// The agents this source found, where the review asked for them.
  Future<KindReport> importAgents(ImportSelection selection) => _import(
    ImportKind.agents,
    selection,
    (run, data) => run.importAgents(data, selection),
  );

  /// The MCP servers this source found, where the review asked for them.
  Future<KindReport> importMcpServers(ImportSelection selection) => _import(
    ImportKind.mcpServers,
    selection,
    (run, data) => run.importMcpServers(data, selection),
  );

  Future<KindReport> _import(
    ImportKind kind,
    ImportSelection selection,
    Future<KindReport> Function(ImportRun run, ImportData data) write,
  ) async {
    if (!selection.includes(kind)) return KindReport(kind: kind);
    return write(ImportRun(context), await _data());
  }
}
