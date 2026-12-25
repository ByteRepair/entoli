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

  ImportData? _data;
  Object? _readError;

  /// What was read, reading the machine where nothing has been yet. A read
  /// that threw is remembered too, so the kinds that follow fail alike rather
  /// than read again.
  Future<ImportData> _read() async {
    if (_data case final data?) return data;
    if (_readError case final error?) throw error;
    try {
      return _data = await read();
    } catch (e) {
      _readError = e;
      rethrow;
    }
  }

  /// Drops what was read, so the next run reads the machine again. A run
  /// calls it once it is done with this source.
  void forget() {
    _data = null;
    _readError = null;
  }

  /// What this source would import, without writing anything. Reads afresh.
  Future<ImportScan> scan() async {
    forget();
    final data = await _read();
    return ImportScan([ImportRun(context).scanOf(data)]);
  }

  /// The chats this source found, and only those.
  Future<KindReport> importChats(ImportSelection selection) async =>
      ImportRun(context).importChats(await _read(), selection);

  /// The instruction files this source found.
  Future<KindReport> importInstructions(ImportSelection selection) async =>
      ImportRun(context).importInstructions(await _read(), selection);

  /// The skills this source found.
  Future<KindReport> importSkills(ImportSelection selection) async =>
      ImportRun(context).importSkills(await _read(), selection);

  /// The agents this source found.
  Future<KindReport> importAgents(ImportSelection selection) async =>
      ImportRun(context).importAgents(await _read(), selection);

  /// The MCP servers this source found.
  Future<KindReport> importMcpServers(ImportSelection selection) async =>
      ImportRun(context).importMcpServers(await _read(), selection);
}
