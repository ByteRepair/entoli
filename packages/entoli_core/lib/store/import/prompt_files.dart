import "package:path/path.dart" as p;

import "../../model/formatting.dart" show nonBlank;
import "../../model/frontmatter.dart";
import "../../model/import/import_data.dart";
import "../../model/import/import_types.dart";
import "../prompts/skill_validate.dart" show skillSpecKeys;
import "import_files.dart";

/// Reads the markdown prompt files a tool keeps — a skill folder's `SKILL.md`,
/// a legacy command file, an agent's `.md` — into [ImportData]. Composed into
/// every source that has them, so the frontmatter mapping is one rule.
class PromptFiles {
  PromptFiles(this.files);

  final ImportFiles files;

  /// The frontmatter keys that are the spec's, the tool's, or a permission or
  /// model: none of them is kept as Entoli skill metadata.
  static const _notMetadata = {...skillSpecKeys, "model", "tools"};

  /// [path] as an instructions file when it holds text: the user's own where
  /// [projectFolder] is null, else appended to that project.
  Future<void> instructionsFile(
    String path,
    ImportData data, {
    String? projectFolder,
  }) async {
    final issues = data.issuesOf(ImportKind.instructions);
    final text = await files.text(path, issues: issues);
    if (text == null || text.trim().isEmpty) return;
    data.instructions.add(
      ImportedInstructions(
        sourcePath: path,
        text: text,
        projectFolder: projectFolder,
      ),
    );
  }

  /// Each `<name>/SKILL.md` folder directly under [dir].
  Future<void> skillsIn(
    String dir,
    ImportData data, {
    String? projectFolder,
  }) async {
    final issues = data.issuesOf(ImportKind.skills);
    for (final folder in files.dirsIn(dir, issues: issues)) {
      final path = p.join(folder.path, "SKILL.md");
      final text = await files.text(path, issues: issues);
      if (text == null) continue;
      _addSkill(text, path, p.basename(folder.path), data, projectFolder);
    }
  }

  /// Each `*.md` directly under [dir], as a single-file skill.
  Future<void> commandsIn(
    String dir,
    ImportData data, {
    String? projectFolder,
  }) async {
    final issues = data.issuesOf(ImportKind.skills);
    for (final file in files.filesIn(dir, suffix: ".md", issues: issues)) {
      final text = await files.text(file.path, issues: issues);
      if (text == null) continue;
      _addSkill(
        text,
        file.path,
        p.basenameWithoutExtension(file.path),
        data,
        projectFolder,
      );
    }
  }

  /// Each `*.md` under [dir] with instructions in its body, as an agent.
  Future<void> agentsIn(
    String dir,
    ImportData data, {
    String? projectFolder,
  }) async {
    final issues = data.issuesOf(ImportKind.agents);
    for (final file in files.filesIn(dir, suffix: ".md", issues: issues)) {
      if (data.agents.any((a) => a.sourcePath == file.path)) continue;
      final text = await files.text(file.path, issues: issues);
      if (text == null) continue;
      final front = Frontmatter.parse(text);
      final body = front.body;
      if (body.isEmpty) continue;
      data.agents.add(
        ImportedAgent(
          name:
              nonBlank(front.name ?? "") ??
              p.basenameWithoutExtension(file.path),
          description: front.description,
          tools: _toolsOf(front.scalars["tools"]),
          instructions: body,
          sourcePath: file.path,
          projectFolder: projectFolder,
        ),
      );
    }
  }

  void _addSkill(
    String text,
    String path,
    String folderName,
    ImportData data,
    String? projectFolder,
  ) {
    if (data.skills.any((s) => s.sourcePath == path)) return;
    final front = Frontmatter.parse(text);
    final metadata = <String, Object?>{
      ...front.metadata,
      for (final entry in front.scalars.entries)
        if (!_notMetadata.contains(entry.key)) entry.key: entry.value,
    };
    data.skills.add(
      ImportedSkill(
        name: nonBlank(front.name ?? "") ?? folderName,
        description: front.description,
        license: nonBlank(front.scalars["license"] ?? ""),
        compatibility: nonBlank(front.scalars["compatibility"] ?? ""),
        allowedTools: nonBlank(front.scalars["allowed-tools"] ?? ""),
        body: front.body,
        metadata: metadata,
        sourcePath: path,
        projectFolder: projectFolder,
      ),
    );
  }

  static Set<String>? _toolsOf(String? raw) {
    if (raw == null) return null;
    final ids = {
      for (final part in raw.split(","))
        if (part.trim().isNotEmpty) part.trim(),
    };
    return ids.isEmpty ? null : ids;
  }
}
