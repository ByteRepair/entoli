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

  /// Reads the file, once before a scan or run. A file that will not read is
  /// kept aside as `imports.json.corrupt` and the run starts from an empty
  /// ledger, so what it held is never silently overwritten by the next write.
  Future<ImportLedger> load() async {
    _ledger = const ImportLedger();
    final file = _config.fs.file(_config.importsFile);
    if (!file.existsSync()) return _ledger;
    try {
      final raw = await file.readAsString();
      _ledger = ImportLedger.fromJson(jsonDecode(raw));
      return _ledger;
    } catch (e) {
      logFailure("import", "the import ledger could not be read", e);
      try {
        await file.rename("${_config.importsFile}.corrupt");
      } catch (renameError) {
        logFailure(
          "import",
          "the corrupt ledger could not be kept",
          renameError,
        );
      }
      return _ledger;
    }
  }

  @override
  bool has(ImportTool tool, String sourceId) => _ledger.has(tool, sourceId);

  @override
  Future<void> record(ImportTool tool, String sourceId, {String? chat}) async {
    _ledger = _ledger.record(tool, sourceId, chat: chat);
    final dir = _config.fs.directory(p.dirname(_config.importsFile));
    if (!dir.existsSync()) dir.createSync(recursive: true);
    await _write.write(_config.importsFile, jsonEncode(_ledger.toJson()));
  }
}
