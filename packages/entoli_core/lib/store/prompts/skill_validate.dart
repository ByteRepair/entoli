// Validating a SKILL.md against the Agent Skills spec, so a non-conformant
// skill is refused at import and at `create_skill`, skipped at load, and
// explained on the skill view page — rather than loaded and rendered oddly.
//
// Entoli's per-client keys (`argument-hint`, `user-invocable`,
// `disable-model-invocation`) live under the spec's `metadata:` map, which is
// the spec's own extension point, so conforming skills carry them and nothing
// here reads a key the spec does not name.
import "dart:convert";
import "dart:typed_data";

import "package:path/path.dart" as p;

import "../../model/cards/layout.dart";
import "../../model/cards/skill_card.dart";
import "../../model/frontmatter.dart";
import "../../model/prompt_library.dart";

/// The frontmatter keys the Agent Skills spec names, which is also the whole
/// whitelist: any other top-level key is a problem.
const skillSpecKeys = {
  "name",
  "description",
  "license",
  "compatibility",
  "metadata",
  "allowed-tools",
};

/// The caps the spec puts on the fields, named here and interpolated into the
/// `create_skill` tool description beside it, so the model is not taught a
/// number the validator would refuse.
const skillNameMax = 64;
const skillDescriptionMax = 1024;
const skillCompatibilityMax = 500;

/// [skillSpecKeys] sorted once — the worded form of the whitelist.
final _allowedKeys = skillSpecKeys.toList()..sort();

/// Why a SKILL.md does not conform. One problem per line, worded for a person
/// — the import refusal joins them, the view page shows them one to a line.
/// [name] is the name the skill would carry (frontmatter's, else [folderName]'s
/// — the same rule the loader applies); [folderName] is the directory it sits
/// in, where it has one, since the spec requires the two to match.
List<String> skillProblems({
  required String name,
  required String? description,
  required Map<String, String> frontmatter,
  String? folderName,
}) {
  final problems = [..._nameProblems(name)];
  if (description == null || description.trim().isEmpty) {
    problems.add("no description in the SKILL.md frontmatter");
  } else if (description.length > skillDescriptionMax) {
    problems.add(
      "description is ${description.length} characters (max $skillDescriptionMax)",
    );
  }
  for (final key in frontmatter.keys) {
    if (skillSpecKeys.contains(key)) continue;
    problems.add(
      "unknown frontmatter key \"$key\" (allowed: ${_allowedKeys.join(", ")})",
    );
  }
  final compatibility = frontmatter["compatibility"];
  if (compatibility != null && compatibility.length > skillCompatibilityMax) {
    problems.add(
      "compatibility is ${compatibility.length} characters "
      "(max $skillCompatibilityMax)",
    );
  }
  if (folderName != null && name != folderName) {
    problems.add(
      "frontmatter name \"$name\" does not match the folder \"$folderName\"",
    );
  }
  return problems;
}

final _skillNameRe = RegExp(r"^[a-z0-9]+(-[a-z0-9]+)*$");

/// The spec's `name` rule: 1-64 characters, lowercase letters, digits and
/// hyphens, no leading/trailing/consecutive hyphen.
bool skillNameOk(String name) =>
    name.isNotEmpty &&
    name.length <= skillNameMax &&
    _skillNameRe.hasMatch(name);

List<String> _nameProblems(String name) {
  if (name.isEmpty) {
    return [
      "no name — not in the frontmatter and the folder is not named "
          "either",
    ];
  }
  if (name.length > skillNameMax) {
    return ["name is ${name.length} characters (max $skillNameMax)"];
  }
  if (!skillNameOk(name)) {
    return [
      "name \"$name\" is not lowercase letters, digits and hyphens "
          "with no doubled or leading/trailing hyphen",
    ];
  }
  return const [];
}

/// The problems of the frontmatter a skill's SKILL.md parsed to, against the
/// folder it would be served from — the whole validation, runnable wherever a
/// [Frontmatter] is already in hand (loader, import, generators).
List<String> skillFrontmatterProblems(Frontmatter parsed, String folderName) =>
    skillProblems(
      name: parsed.name ?? folderName,
      description: parsed.description,
      frontmatter: parsed.scalars,
      folderName: folderName,
    );

/// The problems of a skill the library already built — [document] is the
/// skill document a loader produced, and [folderName] the directory it was
/// read from. The name-fallback rule is `_skillDocument`'s already
/// ([PromptDocument.name] carries it), so this applies the rest of the
/// validation beside it.
List<String> skillDocumentProblems(
  PromptDocument document,
  String folderName,
) => [
  ...skillProblems(
    name: document.name,
    description: document.description,
    frontmatter: document.frontmatter,
    folderName: folderName,
  ),
  ...skillCardProblems(document.cards),
];

/// The folder a skill's cards are in: `<name>.xml` each, and `<name>.lua`
/// beside it for one that is dynamic.
const skillCardsDir = "ui";

/// The name of the card whose layout is at [relativePath] in a skill, or
/// null where it is not a card's layout.
String? skillCardName(String relativePath) {
  final parts = p.posix.split(relativePath.replaceAll(r"\", "/"));
  if (parts.length != 2 || parts.first != skillCardsDir) return null;
  if (p.extension(parts.last) != ".xml") return null;
  return p.basenameWithoutExtension(parts.last);
}

/// A skill's cards, out of the [paths] of its files, each inside the skill,
/// read by [text]. The one reader of a skill's cards, wherever its files are.
Map<String, SkillCard> skillCardsFrom(
  Iterable<String> paths,
  String? Function(String path) text,
) => {
  for (final name in paths.map(skillCardName).nonNulls)
    name: SkillCard(
      skillCardWithFiles(text("$skillCardsDir/$name.xml") ?? "", text),
      script: text("$skillCardsDir/$name.lua"),
    ),
};

/// A skill's cards out of its files, each a path inside the skill and its
/// bytes, as a package and the skill view page hold them.
Map<String, SkillCard> skillCardsIn(Iterable<(String, Uint8List)> files) {
  final byPath = {
    for (final (path, bytes) in files) path.replaceAll(r"\", "/"): bytes,
  };
  return skillCardsFrom(
    byPath.keys,
    (path) => switch (byPath[path]) {
      final bytes? => utf8.decode(bytes, allowMalformed: true),
      null => null,
    },
  );
}

/// [xml], a skill's card, with the files its `<svg src="…">` name read in by
/// [file], which answers for a path inside the skill. `src` is relative to
/// the card's own folder, and cannot reach outside the skill.
String skillCardWithFiles(
  String xml,
  String? Function(String skillPath) file,
) => inlineSvgFiles(xml, (src) {
  final path = p.posix.normalize(p.posix.join(skillCardsDir, src));
  if (p.posix.isAbsolute(src) || path.startsWith("..")) return null;
  return file(path);
});

/// Why a skill's cards would not draw or move, each problem naming its file.
List<String> skillCardProblems(Map<String, SkillCard> cards) => [
  for (final MapEntry(key: name, value: card) in cards.entries) ...[
    if (!skillNameOk(name))
      "$skillCardsDir/$name.xml: a card's name is lowercase letters, digits "
          "and hyphens",
    ...card.problems(name),
  ],
];
