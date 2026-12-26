import "dart:convert";

import "package:path/path.dart" as p;

import "../../model/config.dart";
import "../../model/documents.dart" show RenameWriter;
import "../../model/import/import_ledger.dart";
import "../../model/import/import_tool.dart";
import "../../model/log.dart" show logFailure;

/// [ImportLedger] at `<dataDir>/imports.json`: read before a run, written as
/// each conversation lands so a run that stops halfway keeps what it finished.
class ImportLedgerStore implements ImportLedgerPort {
  ImportLedgerStore(this._config) : _write = RenameWriter(_config.fs);

  final AppConfig _config;
  final RenameWriter _write;
  ImportLedger _ledger = const ImportLedger();

  /// Reads the file, once before a scan or run. A file that will not parse is
  /// kept aside as `imports.json.corrupt` and the run starts from an empty
  /// ledger, so what it held is never silently overwritten by the next write.
  /// A file that could not be read is left where it is: a transient failure
  /// must not throw away what the ledger holds.
  Future<void> load() async {
    final file = _config.fs.file(_config.importsFile);
    if (!file.existsSync()) {
      _ledger = const ImportLedger();
      return;
    }
    final String raw;
    try {
      raw = await file.readAsString();
    } catch (e) {
      // Keep the copy already held: a transient read failure must not make
      // every imported session look new and overwrite what the file held.
      logFailure("import", "the import ledger could not be read", e);
      return;
    }
    try {
      _ledger = ImportLedger.fromJson(jsonDecode(raw));
    } catch (e) {
      logFailure("import", "the import ledger could not be parsed", e);
      _ledger = const ImportLedger();
      try {
        await file.rename("${_config.importsFile}.corrupt");
      } catch (renameError) {
        logFailure(
          "import",
          "the corrupt ledger could not be kept",
          renameError,
        );
      }
    }
  }

  @override
  bool has(ImportTool tool, String sourceId) => _ledger.has(tool, sourceId);

  @override
  String? projectAt(String folder) => _ledger.projectAt(folder);

  @override
  Future<void> record(ImportTool tool, String sourceId, {String? chat}) =>
      _save(_ledger.record(tool, sourceId, chat: chat));

  @override
  Future<void> recordProject(String folder, String name) =>
      _save(_ledger.recordProject(folder, name));

  /// Writes [next] before it is held in memory, so a failed write leaves the
  /// two in step.
  Future<void> _save(ImportLedger next) async {
    final dir = _config.fs.directory(p.dirname(_config.importsFile));
    if (!dir.existsSync()) dir.createSync(recursive: true);
    await _write.write(_config.importsFile, jsonEncode(next.toJson()));
    _ledger = next;
  }
}
