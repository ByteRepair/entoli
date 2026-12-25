import "import_context.dart";
import "import_tool.dart";
import "import_types.dart";

/// The base of every import source, and the interface the UI drives: one
/// child per tool, put into the page's list, which draws a card for each from
/// [tool] and runs [scan] and [import]. Shared machinery is not inherited from
/// here — it is composed in through [context]'s collaborators.
abstract class ImportSource {
  const ImportSource(this.context);

  final ImportContext context;

  /// Which tool this source reads, and the mark its card wears.
  ImportTool get tool;

  /// What this source would import, without writing anything.
  Future<ImportScan> scan();

  /// Imports what [selection] asks for and reports what it wrote.
  Future<ImportReport> import(ImportSelection selection);
}
