import "dart:convert";
import "dart:io";
import "dart:typed_data";

import "package:path/path.dart" as p;
import "package:entoli_core/model/cards/card_preview.dart";
import "package:entoli_core/model/cards/skill_card.dart";
import "package:entoli_core/model/config.dart";
import "package:entoli_core/model/frontmatter.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/store/prompts/skill_import.dart";
import "package:entoli_core/store/prompts/skill_validate.dart";

import "../../core/platform/platform.dart" as platform;
import "../../data/prompts/prompt_export.dart" show skillSourceEntries;

/// A project's own skills on disk: what each folder is wrong about, and
/// every write a page makes to them, each through the directory's lock.
class SkillFiles {
  const SkillFiles(this.config, {this.project});

  final AppConfig config;

  /// Null is the default project.
  final String? project;

  String _dir(String? project) =>
      config.promptsDir(CompletionKind.skill, project: project);

  /// Each folder in this project's own directory, and what it is wrong about:
  /// the rules the loader skips on, so a skipped skill is a row of its own.
  Future<Map<String, List<String>>> own() async {
    final dir = Directory(_dir(project));
    if (!dir.existsSync()) return const {};
    final folders = [
      await for (final entity in dir.list())
        if (entity is Directory) (p.basename(entity.path), entity.path),
    ];
    // The reads are independent, so they go out together.
    final answers = await Future.wait([
      for (final (name, path) in folders) _problems(path, name),
    ]);
    return {for (final (i, (name, _)) in folders.indexed) name: answers[i]};
  }

  /// A folder with no SKILL.md in it is a problem of its own; the loader
  /// skips it silently, this makes it a row.
  Future<List<String>> _problems(String path, String folderName) async {
    final file = File(p.join(path, "SKILL.md"));
    if (!file.existsSync()) return ["no SKILL.md in it"];
    try {
      return [
        ...skillFrontmatterProblems(
          Frontmatter.parse(await file.readAsString()),
          folderName,
        ),
        ...skillCardProblems(await _cardsIn(path)),
      ];
    } catch (e) {
      return ["SKILL.md could not be read: $e"];
    }
  }

  static Future<Map<String, SkillCard>> _cardsIn(String skillDir) async {
    final dir = Directory(p.join(skillDir, skillCardsDir));
    if (!dir.existsSync()) return const {};
    return skillCardsIn([
      await for (final entity in dir.list(recursive: true))
        if (entity is File)
          (p.relative(entity.path, from: skillDir), await entity.readAsBytes()),
    ]);
  }

  /// Whether [name] is already installed in [target].
  bool has(String name, {String? target}) =>
      Directory(skillDirectory(config, name, project: target)).existsSync();

  Future<void> install(SkillPackage package, {String? target}) => platform
      .readOnlyDirs
      .skills(_dir(target))
      .write(() => installSkillPackage(config, package, project: target));

  /// A new skill called [name] in [target]: a SKILL.md holding its
  /// frontmatter and a heading to write the procedure under.
  Future<void> create(String name, String description, {String? target}) =>
      install(
        SkillPackage(name, [
          ("SKILL.md", utf8.encode(_newSkillMd(name, description))),
        ]),
        target: target,
      );

  /// [work] with [target]'s skills directory writable, relocked after:
  /// what each write of an editor open on one of its skills runs under.
  Future<T> whileWritable<T>(Future<T> Function() work, {String? target}) =>
      platform.readOnlyDirs.skills(_dir(target)).write(work);

  Future<void> delete(String name) =>
      platform.readOnlyDirs.skills(_dir(project)).write(() async {
        await Directory(
          skillDirectory(config, name, project: project),
        ).delete(recursive: true);
      });
}

// JSON's quoting is YAML's double-quoted scalar, and survives a `: `.
String _newSkillMd(String name, String description) =>
    "---\nname: $name\ndescription: ${jsonEncode(description)}\n---\n\n"
    "# $name\n\nWhat the agent does when this skill is loaded, step by step.\n";

/// What a skill's page says where its files could not be read.
const skillUnreadable =
    "The skill's files could not be read. It may have been removed.";

/// A skill as its view page shows it: its SKILL.md read, what its
/// frontmatter is wrong about, its other files, and its cards drawn.
typedef SkillDetail = ({
  Frontmatter? skillMd,
  List<String> problems,
  List<(String, Uint8List)> files,
  List<CardPreview> previews,
});

/// [name]'s files as the library serves them — this project's own, a bundled
/// preset, or the default project's — or null where none could be read.
Future<SkillDetail?> skillDetail(
  AppConfig config,
  String name, {
  String? project,
}) async {
  final entries = await skillSourceEntries(config, name, project: project);
  return entries == null ? null : skillDetailOf(name, entries);
}

/// [entries], a skill's files as they sit in its folder called [name], as
/// its view page shows them: from the library or from a package to install.
SkillDetail skillDetailOf(String name, List<(String, Uint8List)> entries) {
  final skillMd = entries.where((e) => e.$1 == "SKILL.md").firstOrNull;
  final parsed = skillMd == null
      ? null
      : Frontmatter.parse(utf8.decode(skillMd.$2));
  final cards = skillCardsIn(entries);
  return (
    skillMd: parsed,
    problems: parsed == null
        ? const <String>[]
        : [
            ...skillProblems(
              name: parsed.name ?? name,
              description: parsed.description,
              frontmatter: parsed.scalars,
              folderName: name,
            ),
            ...skillCardProblems(cards),
          ],
    files: entries.where((e) => e.$1 != "SKILL.md").toList()
      ..sort((a, b) => a.$1.compareTo(b.$1)),
    previews: CardPreview.of(cards, parsed?.cards ?? const {}),
  );
}
