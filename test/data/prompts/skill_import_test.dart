import "dart:io";
import "dart:typed_data";

import "package:archive/archive.dart";
import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;
import "package:entoli_core/store/prompts/prompt_sources.dart";
import "package:entoli_core/store/prompts/skill_import.dart";
import "package:file/local.dart";
import "package:entoli_core/model/models.dart";

import "../../harness.dart";

/// A `.skill` zip from [files] of relative-path to content, wrapped in a
/// single top-level [folder] where one is given — the shape `package_skill.py`
/// writes.
Uint8List skillZip(Map<String, String> files, {String? folder}) {
  final archive = Archive();
  for (final entry in files.entries) {
    final name = folder == null ? entry.key : "$folder/${entry.key}";
    archive.add(ArchiveFile.string(name, entry.value));
  }
  return ZipEncoder().encodeBytes(archive);
}

const _skillMd =
    "---\nname: review\ndescription: look it over\n---\n\nReview \$ARGUMENTS.\n";

const _update = "function update(data, event) return data end";

void main() {
  group("parseSkillPackage", () {
    test("names the skill by its frontmatter over the folder it came from", () {
      final package = parseSkillPackage(
        skillZip({
          "SKILL.md":
              "---\nname: review\ndescription: look it over\n---\n\nReview \$ARGUMENTS.\n",
          "scripts/run.sh": "#!/bin/sh\n",
        }, folder: "packaged"),
      );

      expect(package.name, "review");
      expect(
        package.entries.map((e) => e.$1),
        containsAll(["SKILL.md", "scripts/run.sh"]),
      );
      // The top folder is stripped, so nothing lands in a packager's sub-tree.
      expect(
        package.entries.map((e) => e.$1),
        isNot(contains("packaged/SKILL.md")),
      );

      // Without a name in the frontmatter, the folder is the name — the zip's
      // own folder, which is the only name there is.
      final bare = parseSkillPackage(
        skillZip({
          "SKILL.md": "---\ndescription: d\n---\n\nBody.\n",
        }, folder: "review"),
      );
      expect(bare.name, "review");

      // And frontmatter beats the zip folder when both say something.
      final other = parseSkillPackage(
        skillZip({
          "SKILL.md": "---\nname: other-name\ndescription: d\n---\n\nBody.\n",
        }, folder: "review"),
      );
      expect(other.name, "other-name");
    });

    test("a package with no description is refused", () {
      expect(
        () => parseSkillPackage(
          skillZip({"SKILL.md": "---\nname: bare\n---\n\nBody.\n"}),
        ),
        throwsA(
          isA<SkillImportException>().having(
            (e) => e.message,
            "message",
            "no description in the SKILL.md frontmatter",
          ),
        ),
      );
    });

    test("a package whose card would not draw is refused", () {
      expect(
        () => parseSkillPackage(
          skillZip({
            "SKILL.md": _skillMd,
            "ui/summary.xml": "<card><img/></card>",
          }),
        ),
        throwsA(
          isA<SkillImportException>().having(
            (e) => e.message,
            "message",
            "ui/summary.xml: unknown element <img> (in card)",
          ),
        ),
      );
    });

    test("a zip with no SKILL.md is refused", () {
      expect(
        () => parseSkillPackage(skillZip({"notes.md": "hi"})),
        throwsA(
          isA<SkillImportException>().having(
            (e) => e.message,
            "message",
            "there is no SKILL.md in it",
          ),
        ),
      );
    });

    test("bytes that are not a zip are refused", () {
      expect(
        () => parseSkillPackage(Uint8List.fromList([0, 1, 2, 3])),
        throwsA(
          isA<SkillImportException>().having(
            (e) => e.message,
            "message",
            "it is not a zip file",
          ),
        ),
      );
    });

    test("a name that cannot be a folder is refused", () {
      final package = skillZip({
        "SKILL.md": "---\nname: a/b\ndescription: d\n---\n\nBody.\n",
      });
      expect(
        () => parseSkillPackage(package),
        throwsA(
          isA<SkillImportException>().having(
            (e) => e.message,
            "message",
            "its name cannot be a folder name",
          ),
        ),
      );
    });
  });

  group("installSkillPackage", () {
    test("a skill lands in the user's skills directory", () async {
      final config = tempConfig();
      final package = parseSkillPackage(
        skillZip({
          "SKILL.md": _skillMd,
          "scripts/run.sh": "#!/bin/sh\n",
        }, folder: "review"),
      );

      await installSkillPackage(config, package);

      final dir = p.join(config.promptsDir(CompletionKind.skill), package.name);
      expect(File(p.join(dir, "SKILL.md")).existsSync(), isTrue);
      expect(File(p.join(dir, "scripts", "run.sh")).existsSync(), isTrue);
    });

    test(
      "re-importing replaces: a file the new packaging dropped is gone",
      () async {
        final config = tempConfig();
        final first = parseSkillPackage(
          skillZip({
            "SKILL.md": _skillMd,
            "obsolete.sh": "old\n",
          }, folder: "review"),
        );
        await installSkillPackage(config, first);
        final second = parseSkillPackage(
          skillZip({
            "SKILL.md": "---\nname: review\ndescription: v2\n---\n\nv2\n",
          }, folder: "review"),
        );

        await installSkillPackage(config, second);

        final dir = p.join(
          config.promptsDir(CompletionKind.skill),
          second.name,
        );
        expect(File(p.join(dir, "obsolete.sh")).existsSync(), isFalse);
        expect(
          File(p.join(dir, "SKILL.md")).readAsStringSync(),
          contains("v2"),
        );
      },
    );

    test("an entry that tries to escape is kept inside the skill", () async {
      final config = tempConfig();
      final package = parseSkillPackage(
        skillZip({
          "SKILL.md": "---\nname: safe\ndescription: d\n---\n\nBody.\n",
          "../evil.txt": "escaped\n",
        }),
      );

      await installSkillPackage(config, package);

      final skillsDir = config.promptsDir(CompletionKind.skill);
      expect(
        File(p.join(skillsDir, package.name, "evil.txt")).existsSync(),
        isTrue,
      );
      // The path the entry named for itself did not reach the skills' parent.
      expect(File(p.join(skillsDir, "evil.txt")).existsSync(), isFalse);
      expect(
        File(p.join(p.dirname(skillsDir), "evil.txt")).existsSync(),
        isFalse,
      );
    });
  });

  group("loadSkillDirectories", () {
    late Directory skills;

    setUp(() => skills = Directory.systemTemp.createTempSync("skills"));
    tearDown(() => skills.deleteSync(recursive: true));

    void write(String path, String content) =>
        File(p.join(skills.path, "review", path))
          ..createSync(recursive: true)
          ..writeAsStringSync(content);

    test("reads a skill's cards from its ui folder", () async {
      write("SKILL.md", _skillMd);
      write("ui/summary.xml", "<card><text>{title}</text></card>");
      write("ui/notes.txt", "not a card");

      final [skill] = await loadSkillDirectories(
        const LocalFileSystem(),
        skills.path,
      );

      expect(skill.cards.keys, ["summary"]);
      expect(
        skill.cards["summary"]!.layout,
        "<card><text>{title}</text></card>",
      );
      expect(skill.cards["summary"]!.script, isNull);
    });

    test("reads a card's script from beside it", () async {
      write("SKILL.md", _skillMd);
      write("ui/pager.xml", '<card><button on="next">Next</button></card>');
      write("ui/pager.lua", _update);

      final [skill] = await loadSkillDirectories(
        const LocalFileSystem(),
        skills.path,
      );

      expect(skill.cards["pager"]!.script, _update);
    });

    test("loads a card with buttons and no script yet", () async {
      write("SKILL.md", _skillMd);
      write("ui/pager.xml", '<card><button on="next">Next</button></card>');

      final [skill] = await loadSkillDirectories(
        const LocalFileSystem(),
        skills.path,
      );

      expect(skill.cards["pager"]!.script, isNull);
    });

    test("skips a skill whose script defines no update", () async {
      write("SKILL.md", _skillMd);
      write("ui/pager.xml", '<card><button on="next">Next</button></card>');
      write("ui/pager.lua", "function step(data) return data end");

      expect(
        await loadSkillDirectories(const LocalFileSystem(), skills.path),
        isEmpty,
      );
    });

    test("reads in the drawings a card names", () async {
      write("SKILL.md", _skillMd);
      write("ui/summary.xml", '<card><svg src="icons/sun.svg"/></card>');
      write("ui/icons/sun.svg", '<svg viewBox="0 0 1 1"><rect/></svg>');

      final [skill] = await loadSkillDirectories(
        const LocalFileSystem(),
        skills.path,
      );

      expect(skill.cards["summary"]!.layout, contains("<rect/>"));
      expect(skill.cards["summary"]!.layout, isNot(contains("src=")));
    });

    test("does not read in a file outside the skill", () async {
      write("SKILL.md", _skillMd);
      write("ui/summary.xml", '<card><svg src="../../other.svg"/></card>');
      File(
        p.join(skills.path, "other.svg"),
      ).writeAsStringSync("<svg><rect/></svg>");

      expect(
        await loadSkillDirectories(const LocalFileSystem(), skills.path),
        isEmpty,
      );
    });

    test("skips a skill whose card would not draw", () async {
      write("SKILL.md", _skillMd);
      write("ui/summary.xml", "<card><img/></card>");

      expect(
        await loadSkillDirectories(const LocalFileSystem(), skills.path),
        isEmpty,
      );
    });
  });
}
