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

  /// Whether the file may be written: cleared when it could not be read or
  /// kept aside, so the next write cannot destroy what it held.
  bool _writable = true;
  bool _warned = false;

  /// Reads the file, once before a scan or run. A file that will not parse is
  /// kept aside as `imports.json.corrupt` and the run starts from an empty
  /// ledger, so what it held is never silently overwritten by the next write.
  /// A file that could not be read is left where it is: a transient failure
  /// must not throw away what the ledger holds.
  Future<void> load() async {
    final file = _config.fs.file(_config.importsFile);
    if (!file.existsSync()) {
      _ledger = const ImportLedger();
      _writable = true;
      return;
    }
    final String raw;
    try {
      raw = await file.readAsString();
    } catch (e) {
      // Keep the copy already held: a transient read failure must not make
      // every imported session look new and overwrite what the file held.
      logFailure("import", "the import ledger could not be read", e);
      _writable = false;
      return;
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        throw const FormatException("not a ledger object");
      }
      final parsed = ImportLedger.fromJson(decoded);
      // A non-empty object none of whose keys read as a ledger is not one this
      // build understands: keep it aside rather than write over it.
      if (decoded.isNotEmpty &&
          parsed.entries.isEmpty &&
          parsed.projects.isEmpty) {
        throw const FormatException("no ledger entries");
      }
      _ledger = parsed;
      _writable = true;
    } catch (_) {
      // No exception here: the decoder's message quotes the file, which holds
      // session ids and folder paths.
      logFailure("import", "the import ledger could not be parsed");
      try {
        await file.rename("${_config.importsFile}.corrupt");
        _ledger = const ImportLedger();
        _writable = true;
      } catch (renameError) {
        logFailure(
          "import",
          "the corrupt ledger could not be kept",
          renameError,
        );
        _writable = false;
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
    if (!_writable) {
      if (!_warned) {
        _warned = true;
        logFailure("import", "the import ledger is not being saved");
      }
      // Still held in memory so this run does not import the same session
      // twice; only the file is left as it was.
      _ledger = next;
      return;
    }
    final dir = _config.fs.directory(p.dirname(_config.importsFile));
    if (!dir.existsSync()) dir.createSync(recursive: true);
    await _write.write(_config.importsFile, jsonEncode(next.toJson()));
    _ledger = next;
  }
}
