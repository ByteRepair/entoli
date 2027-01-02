// Validating a SKILL.md against the Agent Skills spec, so a non-conformant
// skill is refused at import and at `create_skill`, and skipped at load.
//
// Entoli's per-client keys (`argument-hint`, `user-invocable`,
// `disable-model-invocation`) live under the spec's `metadata:` map, the spec's
// own extension point, so nothing here reads a key the spec does not name.
import "dart:convert";
import "dart:typed_data";

import "package:file/file.dart";
import "package:path/path.dart" as p;

import "../../model/cards/layout.dart";
import "../../model/cards/skill_card.dart";
import "../../model/frontmatter.dart";
import "../../model/prompt_library.dart";

/// The frontmatter keys the Agent Skills spec names: any other top-level key is
/// a problem.
const skillSpecKeys = {
  "name",
  "description",
  "license",
  "compatibility",
  "metadata",
  "allowed-tools",
};

/// The caps the spec puts on the fields, also interpolated into the
/// `create_skill` tool description so the model is not taught a number the
/// validator refuses.
const skillNameMax = 64;
const skillDescriptionMax = 1024;
const skillCompatibilityMax = 500;

/// [skillSpecKeys] sorted once — the worded form of the whitelist.
final _allowedKeys = skillSpecKeys.toList()..sort();

/// Why a SKILL.md does not conform. One problem per line, worded for a person.
/// [name] is the name the skill would carry (frontmatter's, else the folder's);
/// [folderName] is the directory it sits in. [cards] are the skill's, whose
/// problems are its too.
List<String> skillProblems({
  required String name,
  required String? description,
  required Map<String, String> frontmatter,
  String? folderName,
  SkillCards cards = SkillCards.none,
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
  return [...problems, ...cards.problems];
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
/// folder it would be served from — runnable wherever a [Frontmatter] is
/// already in hand.
List<String> skillFrontmatterProblems(
  Frontmatter parsed,
  String folderName, {
  SkillCards cards = SkillCards.none,
}) => skillProblems(
  name: parsed.name ?? folderName,
  description: parsed.description,
  frontmatter: parsed.scalars,
  folderName: folderName,
  cards: cards,
);

/// The problems of a skill the library already built — [document] is the
/// document a loader produced, and [folderName] the directory it was read from.
/// The name-fallback rule is `_skillDocument`'s already.
List<String> skillDocumentProblems(
  PromptDocument document,
  String folderName,
) => skillProblems(
  name: document.name,
  description: document.description,
  frontmatter: document.frontmatter,
  folderName: folderName,
  cards: SkillCards(document.cards),
);

/// A skill's cards: each `ui/<name>.xml`, by name, with the files its
/// `<svg src="…">` name read in, and its `ui/<name>.lua` where it is dynamic.
/// A `src` is relative to the card's folder and cannot reach outside the skill.
class SkillCards {
  const SkillCards(this.byName);

  static const none = SkillCards({});

  static const dir = skillCardsDir;

  /// Out of a skill's text [files], which can hold no image: an `<img>`
  /// naming one is a missing file.
  factory SkillCards.of(Map<String, String> files) {
    final byPath = {
      for (final MapEntry(:key, :value) in files.entries)
        key.replaceAll(r"\", "/"): value,
    };
    return SkillCards._read(byPath.keys, (path) => byPath[path], (_) => null);
  }

  /// Out of a skill's [files] as bytes, as a package holds them.
  factory SkillCards.ofBytes(Iterable<(String, Uint8List)> files) {
    final byPath = {
      for (final (path, bytes) in files) path.replaceAll(r"\", "/"): bytes,
    };
    return SkillCards._read(
      byPath.keys,
      (path) => switch (byPath[path]) {
        final bytes? => utf8.decode(bytes, allowMalformed: true),
        null => null,
      },
      (path) => byPath[path],
    );
  }

  static Future<SkillCards> load(FileSystem fs, String skillDir) async {
    final folder = fs.directory(p.join(skillDir, dir));
    if (!folder.existsSync()) return none;
    File? existing(String path) {
      final file = fs.file(p.join(skillDir, path));
      return file.existsSync() ? file : null;
    }

    return SkillCards._read(
      [
        await for (final entity in folder.list())
          if (entity is File)
            p.posix.joinAll(p.split(p.relative(entity.path, from: skillDir))),
      ],
      (path) => existing(path)?.readAsStringSync(),
      (path) => existing(path)?.readAsBytesSync(),
    );
  }

  /// The cards among [paths], each read with [text], its drawings inlined
  /// and its images read with [bytes].
  factory SkillCards._read(
    Iterable<String> paths,
    String? Function(String path) text,
    Uint8List? Function(String path) bytes,
  ) => SkillCards({
    for (final name in paths.map(_nameOf).nonNulls)
      name: _card(
        text("$dir/$name.xml")!,
        script: text("$dir/$name.lua"),
        text: _inSkill(text),
        bytes: _inSkill(bytes),
      ),
  });

  /// [read] over a `src` rather than a path in the skill.
  static T? Function(String src) _inSkill<T>(T? Function(String path) read) =>
      (src) => switch (skillPathOf(src)) {
        final path? => read(path),
        null => null,
      };

  /// The card laid out by [xml], its `src`s read with [text] and [bytes].
  static SkillCard _card(
    String xml, {
    String? script,
    required String? Function(String src) text,
    required Uint8List? Function(String src) bytes,
  }) {
    final layout = inlineSvgFiles(xml, text);
    final Set<String> sources;
    try {
      sources = CardLayout.parse(layout).skillImages;
    } on LayoutError {
      return SkillCard(layout, script: script);
    }
    return SkillCard(
      layout,
      script: script,
      images: {for (final src in sources) src: ?bytes(src)},
    );
  }

  final Map<String, SkillCard> byName;

  /// The name of the card at [path], or null where it is not a card's file.
  static String? _nameOf(String path) {
    final parts = p.posix.split(path);
    if (parts.length != 2 || parts.first != dir) return null;
    if (p.extension(parts.last) != ".xml") return null;
    return p.basenameWithoutExtension(parts.last);
  }

  /// Why the cards would not draw, each problem naming its file.
  List<String> get problems => [
    for (final MapEntry(key: name, value: card) in byName.entries) ...[
      if (!skillNameOk(name))
        "$dir/$name.xml: a card's name is lowercase letters, digits and "
            "hyphens",
      ...card.problems(name),
    ],
  ];
}
