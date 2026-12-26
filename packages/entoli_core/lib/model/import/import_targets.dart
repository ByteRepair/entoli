import "../chat_log.dart";
import "import_types.dart";

/// What became of one write into Entoli.
class ImportOutcome {
  /// It was written; [chat] is the chat's id where it became one.
  const ImportOutcome.imported({this.chat})
    : imported = true,
      failed = false,
      note = null;

  /// There was nothing to write, or it is already there.
  const ImportOutcome.skipped(this.note)
    : imported = false,
      failed = false,
      chat = null;

  /// It could not be written.
  const ImportOutcome.failed(this.note)
    : imported = false,
      failed = true,
      chat = null;

  final bool imported;
  final bool failed;
  final String? chat;
  final String? note;
}

/// What became of ensuring a project for a source folder.
class ProjectOutcome {
  const ProjectOutcome(this.name, {required this.created, this.note})
    : failed = false;

  /// The project could not be made.
  const ProjectOutcome.failed()
    : name = null,
      created = false,
      note = null,
      failed = true;

  /// The project's name; null for the default project, which [failed] false
  /// tells apart from a failure.
  final String? name;

  /// True where the project was made, false where an existing one was merged
  /// into.
  final bool created;

  final bool failed;

  /// Something the user should hear about the project, such as a project
  /// folder that was refused.
  final String? note;
}

/// Where the sources write: the port the app implements over its chat
/// repository, settings, skills and agents. A source hands what it read to
/// these rather than touching Entoli's own stores, so every tool's import
/// lands the same way.
abstract class ImportTargets {
  /// The project a source folder lands in — the existing one whose
  /// `projectFolder` is [project]'s folder, else a new one named
  /// [ImportedProject.name]. [setFolder] is the user's say-so to give the
  /// project the source folder as its project folder (a write grant).
  Future<ProjectOutcome> projectFor(
    ImportedProject project, {
    required bool setFolder,
  });

  /// A chat in [project] (null for the default project), with [records] as
  /// its whole conversation.
  Future<ImportOutcome> addChat({
    required String? project,
    required String title,
    required List<ChatRecord> records,
  });

  /// A global instructions file, linked by path rather than copied.
  Future<ImportOutcome> linkInstructions(ImportedInstructions instructions);

  /// A project's own instructions, appended to its workspace's AGENTS.md.
  Future<ImportOutcome> appendProjectInstructions(
    ImportedInstructions instructions,
  );

  Future<ImportOutcome> addSkill(ImportedSkill skill);

  Future<ImportOutcome> addAgent(ImportedAgent agent);

  Future<ImportOutcome> addMcpServer(ImportedMcpServer server);

  /// Tells the app what changed, once a run is over.
  Future<void> refresh();
}
