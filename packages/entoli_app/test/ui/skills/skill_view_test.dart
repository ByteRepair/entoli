import "dart:io";

import "package:entoli_app/core/l10n/translation.dart";
import "package:entoli_core/model/l10n/translation.dart";
import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_app/ui/skills/skill_view.dart";

import "../../harness.dart";

void main() {
  late TestApp app;
  setUp(() => app = TestApp.create());
  tearDown(() => app.dispose());

  Future<void> openSkill(
    WidgetTester tester,
    String name, {
    String? project,
    Phrase? origin,
  }) async {
    await app.pump(
      tester,
      SkillViewPage.library(
        LibrarySkill(
          name,
          project: project,
          origin: origin ?? Phrase((tr) => tr.settings.bundled),
        ),
      ),
    );
    await settleIo(tester);
  }

  testWidgets("a conforming skill shows its body rendered and its files", (
    tester,
  ) async {
    await io(
      tester,
      () => writeSkill(app, "letterbox", metadata: {"author": "me"}),
    );

    await openSkill(tester, "letterbox");

    // Named once, by the bar.
    expect(find.text("letterbox"), findsOneWidget);
    expect(find.text("Bundled"), findsOneWidget);
    expect(find.text("do letterbox"), findsOneWidget);
    expect(find.textContaining("Do letterbox."), findsOneWidget);
    expect(find.text("author"), findsOneWidget);
    expect(find.text("me"), findsOneWidget);
    // No optional spec field is set, so no spec-field row is drawn.
    expect(find.text("License"), findsNothing);
    expect(find.text("Compatibility"), findsNothing);
    expect(find.text("Allowed tools"), findsNothing);
    expect(find.textContaining("does not conform"), findsNothing);
  });

  testWidgets("the optional spec fields are shown where the frontmatter "
      "carries them", (tester) async {
    await io(tester, () async {
      final dir = File(
        "${app.config.promptsDir(CompletionKind.skill)}/letterbox/SKILL.md",
      );
      await dir.create(recursive: true);
      await dir.writeAsString(
        "---\nname: letterbox\ndescription: do letterbox\n"
        "license: MIT\ncompatibility: Requires git\n"
        "allowed-tools: Bash(git:*)\n---\n\nDo letterbox.\n",
      );
    });

    await openSkill(tester, "letterbox");

    expect(find.text("MIT"), findsOneWidget);
    expect(find.text("Requires git"), findsOneWidget);
    expect(find.text("Bash(git:*)"), findsOneWidget);
  });

  testWidgets("its cards are drawn with the frontmatter's data, or with "
      "placeholder text where it gives none", (tester) async {
    await io(tester, () async {
      final dir = "${app.config.promptsDir(CompletionKind.skill)}/letterbox";
      await File("$dir/SKILL.md").create(recursive: true);
      await File("$dir/SKILL.md").writeAsString(
        "---\nname: letterbox\ndescription: do letterbox\nmetadata:\n"
        "  cards:\n    pager: '{\"page\": 3}'\n---\n\nDo letterbox.\n",
      );
      await File("$dir/ui/pager.xml").create(recursive: true);
      await File(
        "$dir/ui/pager.xml",
      ).writeAsString("<card><text>Page {page}</text></card>");
      await File(
        "$dir/ui/place.xml",
      ).writeAsString("<card><text>In {place.name}</text></card>");
    });

    await openSkill(tester, "letterbox");

    expect(find.text("Cards"), findsOneWidget);
    expect(find.text("Page 3"), findsOneWidget);
    expect(find.text("In AAAAA"), findsOneWidget);
    expect(find.text("place · placeholder data"), findsOneWidget);
  });

  testWidgets("a bundled skill's entries come from the embedded const", (
    tester,
  ) async {
    await openSkill(tester, "artifact");

    expect(find.text("artifact"), findsOneWidget);
    expect(
      find.textContaining("Present a result as an interactive HTML"),
      findsOneWidget,
    );
    // skill-creator ships scripts; artifact ships none.
    expect(find.text("Files"), findsNothing);
  });

  testWidgets("a non-conformant folder says the problems, with the way out", (
    tester,
  ) async {
    await io(tester, () async {
      final dir = File(
        "${app.config.promptsDir(CompletionKind.skill)}/Bad-Name/SKILL.md",
      );
      await dir.create(recursive: true);
      await dir.writeAsString("---\nname: Bad-Name\n---\n\nBody.\n");
    });

    await openSkill(
      tester,
      "Bad-Name",
      origin: Phrase((tr) => tr.settings.notLoaded),
    );

    expect(find.text("Not loaded"), findsWidgets);
    expect(find.text("Does not conform"), findsOneWidget);
    expect(find.textContaining("name \"Bad-Name\""), findsOneWidget);
    expect(find.textContaining("no description"), findsOneWidget);
    expect(find.textContaining("Fix the SKILL.md"), findsOneWidget);
  });

  testWidgets("a folder with no SKILL.md is said, not rendered as empty", (
    tester,
  ) async {
    await openSkill(
      tester,
      "nowhere-at-all",
      origin: Phrase((tr) => tr.settings.notLoaded),
    );

    expect(find.textContaining("could not be read"), findsOneWidget);
  });
}
