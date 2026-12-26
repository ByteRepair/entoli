import "../formatting.dart" show safeCut;
import "import_targets.dart";
import "import_types.dart";
import "import_words.dart" as words;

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
    final name = words.slugOf(skill.name);
    if (name.isEmpty) {
      return Future.value(const ImportOutcome.skipped("no name"));
    }
    final description = _descriptionOf(skill.description, skill.body, name);
    return targets.addSkill(
      ImportedSkill(
        name: name,
        description: description,
        license: skill.license,
        compatibility: skill.compatibility,
        allowedTools: skill.allowedTools,
        body: skill.body,
        metadata: skill.metadata,
        sourcePath: skill.sourcePath,
        projectFolder: skill.projectFolder,
      ),
    );
  }

  Future<ImportOutcome> importAgent(ImportedAgent agent) {
    final name = words.slugOf(agent.name);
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
        tools: agent.tools,
        sourcePath: agent.sourcePath,
        projectFolder: agent.projectFolder,
      ),
    );
  }

  /// The description a skill must have: the tool's own, else the first line of
  /// the body, else the name.
  static String _descriptionOf(String? given, String body, String name) {
    final trimmed = given?.trim();
    if (trimmed != null && trimmed.isNotEmpty) return safeCut(trimmed, 1024);
    final first = words.firstLineOf(body);
    if (first.isEmpty) return name;
    return safeCut(first, 1024);
  }
}
