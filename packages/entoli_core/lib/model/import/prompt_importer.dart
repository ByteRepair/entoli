import "import_targets.dart";
import "import_types.dart";
import "import_words.dart";

/// Takes skills, agents and instructions from any source into Entoli through
/// [targets], after turning each into the shape Entoli keeps: a skill's name
/// in the spec's spelling with a description, its extra frontmatter under
/// `metadata:`.
class PromptImporter {
  const PromptImporter(this.targets);

  final ImportTargets targets;

  Future<ImportOutcome> importInstructions(ImportedInstructions instructions) =>
      instructions.projectScoped
      ? targets.appendProjectInstructions(instructions)
      : targets.linkInstructions(instructions);

  Future<ImportOutcome> importSkill(ImportedSkill skill) {
    final name = slugOf(skill.name);
    if (name.isEmpty) {
      return Future.value(const ImportOutcome.skipped("no name"));
    }
    final description = _descriptionOf(skill.description, skill.body, name);
    return targets.addSkill(
      ImportedSkill(
        name: name,
        description: description,
        body: skill.body,
        metadata: skill.metadata,
        sourcePath: skill.sourcePath,
        projectFolder: skill.projectFolder,
      ),
    );
  }

  Future<ImportOutcome> importAgent(ImportedAgent agent) {
    final name = slugOf(agent.name);
    if (name.isEmpty) {
      return Future.value(const ImportOutcome.skipped("no name"));
    }
    if (agent.instructions.trim().isEmpty) {
      return Future.value(const ImportOutcome.skipped("no prompt"));
    }
    return targets.addAgent(
      ImportedAgent(
        name: name,
        description: _descriptionOf(
          agent.description,
          agent.instructions,
          name,
        ),
        instructions: agent.instructions.trim(),
        sourcePath: agent.sourcePath,
        projectFolder: agent.projectFolder,
      ),
    );
  }

  /// [raw] as a skill or agent name: the spec's `^[a-z0-9]+(-[a-z0-9]+)*$`,
  /// at most [skillNameMax] characters.
  static String slugOf(String raw) {
    var slug = raw
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r"[^a-z0-9]+"), "-")
        .replaceAll(RegExp(r"^-+|-+$"), "");
    if (slug.length > 64) {
      slug = slug.substring(0, 64).replaceAll(RegExp(r"-+$"), "");
    }
    return slug;
  }

  /// The description a skill must have: the tool's own, else the first line of
  /// the body, else the name.
  static String _descriptionOf(String? given, String body, String name) {
    final trimmed = given?.trim();
    if (trimmed != null && trimmed.isNotEmpty) {
      return trimmed.length > 1024 ? trimmed.substring(0, 1024) : trimmed;
    }
    final first = firstLineOf(body);
    if (first.isEmpty) return name;
    return first.length > 1024 ? first.substring(0, 1024) : first;
  }
}
