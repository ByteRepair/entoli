import "package:file/file.dart";

import "conversation_importer.dart";
import "import_ledger.dart";
import "import_targets.dart";
import "import_types.dart";
import "prompt_importer.dart";

/// Everything a source is handed: where the machine is, where the ledger and
/// the write side are, and the collaborators it shares with the other sources.
class ImportContext {
  const ImportContext({
    required this.fs,
    required this.home,
    required this.tempDir,
    required this.ledger,
    required this.targets,
    required this.conversations,
    required this.prompts,
    this.projects = const [],
  });

  /// The machine's filesystem: every source reads through it.
  final FileSystem fs;

  /// The user's home directory, under which the tools keep their data.
  final String home;

  /// A directory of this run's own, for a copy of a database to be opened
  /// without touching the user's own files.
  final String tempDir;

  final ImportLedgerPort ledger;
  final ImportTargets targets;

  /// The projects Entoli already has, to merge an imported folder into.
  final List<ExistingProject> projects;

  final ConversationImporter conversations;
  final PromptImporter prompts;
}
