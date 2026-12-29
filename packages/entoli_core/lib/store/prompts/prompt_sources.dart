import "package:file/file.dart";
import "package:path/path.dart" as p;

import "../../model/config.dart";
import "../../model/log.dart";
import "../../model/bundled_prompt_file.dart";
import "../../model/cards/skill_card.dart";
import "../../model/builtin_project.dart" show omadaBaseProject;
import "../../model/models.dart";
import "../../model/project.dart" show defaultProjectDir, omadaFor;
import "../../model/prompt_library.dart";
import "../../model/settings/origin.dart";
import "../../model/settings/settings_repo.dart";
import "../../model/skill_listing.dart";
import "../../model/bundled_skill_data.dart";
import "skill_validate.dart";

/// The tiers in walk order: the default set first, then My Team's where the
/// project runs Omada, then the project's own. Later replaces earlier, so the
/// order is the precedence.
List<String> promptTiers({
  required String? project,
  required SettingsRepo? settings,
}) => _tiersFor(
  project,
  omada: omadaFor(
    project,
    projectOmada:
        settings?.projectAt(SettingsOrigin.here, project: project).omada ??
        false,
  ),
);

/// Where [project]'s prompts are read from on disk, every tier's. Nothing but
/// the app writes them, so this is what launch locks read-only and what a
/// command is kept from. [executable] is a skills directory's, whose scripts
/// run.
List<({String path, bool executable})> promptDirsOf(
  AppConfig config, {
  String? project,
  required SettingsRepo settings,
}) => [
  for (final tier in promptTiers(project: project, settings: settings)) ...[
    (path: config.bundledSkillsDir(project: tier), executable: true),
    (
      path: config.promptsDir(CompletionKind.skill, project: tier),
      executable: true,
    ),
    (
      path: config.promptsDir(CompletionKind.agent, project: tier),
      executable: false,
    ),
  ],
];

List<String> _tiersFor(String? project, {required bool omada}) => [
  defaultProjectDir,
  if (omada && omadaBaseProject != project) omadaBaseProject,
  if (project != null && project != defaultProjectDir) project,
];

/// The presets, embedded in code at build time by `tool/gen_bundled_skills.dart`.
/// The library reads from the const list, not the asset bundle; the disk copy
/// under `skills-bundled/` is a self-healed cache for bash access, written by
/// `installBundledSkills` at startup, which the library never reads.
///
/// Each entry is tagged with the project it belongs to: default's entries are
/// the base set every project inherits, and another project's override a
/// same-named default one for that project alone. See "Skills and agents" in
/// `packages/entoli_core/lib/model/AGENTS.md`.
class BundledPrompts implements PromptSource {
  // Not const: the tiers resolve off the config at first use.
  BundledPrompts({this.config, this.project, this.settings});

  /// Whose filesystem the bundled skills' base directories are written to.
  /// Null loads no skills: a test exercising the agent half alone.
  final AppConfig? config;

  /// The project whose overrides are layered on top of the default set. Null is
  /// the default project, the way it is everywhere else a project is named.
  final String? project;

  /// Where the project's Omada setting is read from; null reads it as off.
  final SettingsRepo? settings;

  /// The tiers this source serves, resolved once per source.
  late final List<String> _tiers = promptTiers(
    project: project,
    settings: settings,
  );

  @override
  Future<List<PromptDocument>> load(CompletionKind kind) async {
    switch (kind) {
      case CompletionKind.skill:
        final config = this.config;
        if (config == null) return const [];
        return _loadBundledSkills(config);
      case CompletionKind.agent:
        return _loadBundledAgents();
    }
  }

  List<PromptDocument> _loadBundledAgents() {
    final documents = <PromptDocument>[];
    for (final tag in _tiers) {
      for (final file in bundledAgentFiles) {
        if (file.project != tag) continue;
        documents.add(
          PromptDocument.parse(CompletionKind.agent, file.name, file.content),
        );
      }
    }
    return documents;
  }

  /// Builds [PromptDocument]s from the embedded skill data, prepending the base
  /// directory as [loadSkillDirectories] does for user skills. Only `SKILL.md`
  /// is parsed — the other files are for bash to reach by path.
  List<PromptDocument> _loadBundledSkills(AppConfig config) {
    final documents = <PromptDocument>[];
    void emitFor(String tag) {
      final bySkill = <String, List<BundledPromptFile>>{};
      for (final file in bundledSkillFiles) {
        if (file.project != tag) continue;
        bySkill.putIfAbsent(file.name, () => []).add(file);
      }
      final baseDir = config.bundledSkillsDir(project: tag);
      for (final entry in bySkill.entries) {
        final skillName = entry.key;
        final skillMd = entry.value.firstWhere(
          (f) => f.relativePath == "SKILL.md",
          orElse: () => entry.value.first,
        );
        try {
          final document = _skillDocument(
            skillName,
            skillMd.content,
            p.join(baseDir, skillName),
            bundled: true,
            cards: SkillCards.of({
              for (final file in entry.value) file.relativePath: file.content,
            }).byName,
          );
          final problems = skillDocumentProblems(document, skillName);
          if (problems.isNotEmpty) {
            logFailure(
              "skills",
              "bundled skill $skillName skipped: ${problems.join("; ")}",
            );
            continue;
          }
          documents.add(document);
        } catch (e) {
          logFailure("skills", "could not parse bundled skill $skillName: $e");
        }
      }
    }

    for (final tag in _tiers) {
      emitFor(tag);
    }
    return documents;
  }
}

/// Whatever the user has put in a project's `skills/` and `agents/`
/// directories, layered over the default set.
class DirectoryPrompts implements PromptSource {
  // Not const, for the same reason [BundledPrompts] is not.
  DirectoryPrompts(this.config, {this.project, this.settings});

  final AppConfig config;

  /// The project whose overrides are layered on top of the default set. Null is
  /// the default project, the way it is everywhere else a project is named.
  final String? project;

  /// Where the project's Omada setting is read from; null reads it as off.
  final SettingsRepo? settings;

  /// The tiers this source serves, resolved once — see
  /// [BundledPrompts._tiers].
  late final List<String> _tiers = promptTiers(
    project: project,
    settings: settings,
  );

  @override
  Future<List<PromptDocument>> load(CompletionKind kind) async {
    final documents = <PromptDocument>[];
    for (final tier in _tiers) {
      documents.addAll(await _loadKind(kind, tier));
    }
    return documents;
  }

  Future<List<PromptDocument>> _loadKind(
    CompletionKind kind,
    String project,
  ) async {
    if (kind == CompletionKind.skill) {
      return loadSkillDirectories(
        config.fs,
        config.promptsDir(kind, project: project),
      );
    }
    return _loadFlat(kind, project);
  }

  Future<List<PromptDocument>> _loadFlat(
    CompletionKind kind,
    String project,
  ) async {
    final directory = config.fs.directory(
      config.promptsDir(kind, project: project),
    );
    if (!directory.existsSync()) return const [];
    final documents = <PromptDocument>[];
    await for (final entity in directory.list()) {
      if (entity is! File || p.extension(entity.path) != ".md") continue;
      documents.add(
        PromptDocument.parse(
          kind,
          p.basenameWithoutExtension(entity.path),
          await entity.readAsString(),
        ),
      );
    }
    return documents;
  }
}

/// The skills under [directory]: one folder holding a `SKILL.md` each. The
/// document's name is the frontmatter's `name` where it has one, the folder's
/// otherwise, which the spec requires to match.
///
/// A folder whose `SKILL.md` cannot be read, or whose frontmatter does not
/// conform, is skipped with a line in the log.
Future<List<PromptDocument>> loadSkillDirectories(
  FileSystem fs,
  String directory,
) async {
  final root = fs.directory(directory);
  if (!root.existsSync()) return const [];
  final documents = <PromptDocument>[];
  await for (final entity in root.list()) {
    if (entity is! Directory) continue;
    final folderName = p.basename(entity.path);
    final file = fs.file(p.join(entity.path, "SKILL.md"));
    try {
      if (!file.existsSync()) continue;
      final document = _skillDocument(
        folderName,
        await file.readAsString(),
        entity.path,
        cards: (await SkillCards.load(fs, entity.path)).byName,
      );
      final problems = skillDocumentProblems(document, folderName);
      if (problems.isNotEmpty) {
        logFailure("skills", "$folderName skipped: ${problems.join("; ")}");
        continue;
      }
      documents.add(document);
    } catch (e) {
      logFailure("skills", "could not read $folderName: $e");
    }
  }
  return documents;
}

/// The one way a skill becomes a [PromptDocument], read from disk or from the
/// embedded const. The name is the frontmatter's where it has one, the folder's
/// otherwise, and the body carries the base directory above the template.
PromptDocument _skillDocument(
  String folderName,
  String skillMd,
  String baseDir, {
  bool bundled = false,
  Map<String, SkillCard> cards = const {},
}) {
  final parsed = PromptDocument.parse(
    CompletionKind.skill,
    folderName,
    skillMd,
  );
  return PromptDocument(
    kind: CompletionKind.skill,
    name: parsed.frontmatter["name"] ?? folderName,
    frontmatter: parsed.frontmatter,
    metadata: parsed.metadata,
    body: "Base directory for this skill: $baseDir\n\n${parsed.body}",
    cards: cards,
    listing: bundled
        ? SkillListing.bundled(parsed.metadata["listing"])
        : SkillListing.installed,
  );
}
