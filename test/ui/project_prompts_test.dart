import "dart:convert";
import "dart:io";
import "dart:typed_data";

import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/store/prompts/skill_import.dart";
import "package:entoli_core/store/prompts/skill_package.dart";
import "package:entoli_core/model/models.dart";
import "package:agent_chat/ui/settings/agents_settings.dart";
import "package:agent_chat/ui/widgets/resettable_field.dart" show LabelledField;
import "package:entoli_core/model/frontmatter.dart";
import "package:entoli_core/view/workspace/workspace_page.dart";
import "package:agent_chat/ui/widgets/install_destination.dart";
import "package:agent_chat/ui/settings/settings_category.dart";

import "../harness.dart";

void main() {
  late TestApp app;

  setUp(() => app = TestApp.create());
  tearDown(() => app.dispose());

  group("the project's skills page", () {
    testWidgets("the project's own entry is editable in its directory; the "
        "default project's is badged Inherited and read-only", (tester) async {
      // Both written before the page opens: the section scans its directory
      // once, the same one look the global page makes.
      await io(tester, () async {
        await app.repo.createProject("work");
        await writeSkill(app, "review");
        await writeSkill(app, "local-note", project: "work");
      });

      await pumpProjectPrompts(tester, app, CompletionKind.skill, "work");
      await reloadLibrary(tester, app, project: "work");

      // The bundled presets sort ahead of the user's entries, and the list
      // scrolls one way: `local-note` is brought up from below `review`
      // first, and `review` is then below it, still a forward scroll away.
      await scrollTo(tester, find.text("local-note"));
      expect(find.text("local-note"), findsOneWidget);
      expect(find.byIcon(Icons.close), findsOneWidget);

      // Removing it deletes the project's own directory, not the default's —
      // tapped while the row is on screen, since bringing `review` up from
      // below would take this one off the top of the window again.
      await tester.tap(find.byIcon(Icons.close));
      await settleIo(tester);
      await tester.tap(find.text("Remove"));
      await settleIo(tester, least: 15);

      final dir = app.config.promptsDir(CompletionKind.skill, project: "work");
      expect(Directory("$dir/local-note").existsSync(), isFalse);
      expect(
        Directory(
          "${app.config.promptsDir(CompletionKind.skill)}/review",
        ).existsSync(),
        isTrue,
      );

      // The default project's entry is badged Inherited and read-only.
      await scrollTo(tester, find.text("review"));
      expect(find.text("review"), findsOneWidget);
      expect(find.text("Inherited"), findsOneWidget);
    });

    testWidgets("an own skill's page says nothing of where it came from and "
        "edits it in the explorer; an inherited one's says so and does not", (
      tester,
    ) async {
      await io(tester, () async {
        await app.repo.createProject("work");
        await writeSkill(app, "review");
        await writeSkill(app, "local-note", project: "work");
      });
      await pumpProjectPrompts(tester, app, CompletionKind.skill, "work");
      await reloadLibrary(tester, app, project: "work");

      await scrollTo(tester, find.text("local-note"));
      await tester.tap(find.text("local-note"));
      await settleIo(tester);
      expect(find.text("Inherited"), findsNothing);
      await tester.tap(find.text("Edit skill"));
      await settleIo(tester, least: 15);
      expect(find.byType(WorkspacePage), findsOneWidget);
      expect(find.text("SKILL.md"), findsOneWidget);

      await tester.binding.handlePopRoute();
      await settleIo(tester, least: 15);
      await tester.binding.handlePopRoute();
      await settleIo(tester);

      await scrollTo(tester, find.text("review"));
      await tester.tap(find.text("review"));
      await settleIo(tester);
      expect(find.text("Inherited"), findsOneWidget);
      expect(find.text("Edit skill"), findsNothing);
    });

    testWidgets("Import shows the picked skill on the skill page, and its "
        "Import button lands it in this project", (tester) async {
      await io(tester, () async {
        await app.repo.createProject("work");
        final file = File("${app.config.dataDir}/letterbox.skill");
        await file.writeAsBytes(
          packageSkillBytes(
            SkillPackage("letterbox", [
              (
                "SKILL.md",
                Uint8List.fromList(
                  utf8.encode(
                    "---\nname: letterbox\ndescription: frames it\n---\n\n"
                    "Frame it.\n",
                  ),
                ),
              ),
            ]),
          ),
        );
        app.chooser.scriptedFiles = [file.path];
      });
      await pumpProjectPrompts(tester, app, CompletionKind.skill, "work");

      await scrollTo(tester, find.text("Import skill"));
      await tester.tap(find.text("Import skill"));
      await settleIo(tester);
      final import = find.widgetWithText(FilledButton, "Import skill");
      expect(import, findsOneWidget);
      expect(find.text("frames it"), findsOneWidget);
      // A project's page imports into itself: no picker.
      expect(find.text("Global"), findsNothing);

      await tester.tap(import);
      await settleIo(tester, least: 20, tries: 80);
      expect(
        File(
          "${skillDirectory(app.config, "letterbox", project: "work")}/SKILL.md",
        ).existsSync(),
        isTrue,
      );
      expect(find.textContaining("Imported letterbox"), findsOneWidget);
    });

    testWidgets("New skill writes the skill and opens its folder in the "
        "explorer, unlocked for each of its writes", (tester) async {
      await io(tester, () => app.repo.createProject("work"));
      await pumpProjectPrompts(tester, app, CompletionKind.skill, "work");
      await tester.tap(find.text("New skill"));
      await settleIo(tester);

      Finder field(String label) => find.descendant(
        of: find.widgetWithText(LabelledField, label),
        matching: find.byType(TextField),
      );
      ButtonStyleButton edit() => tester.widget<ButtonStyleButton>(
        find.ancestor(
          of: find.text("Edit skill"),
          matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
        ),
      );

      await tester.enterText(field("Name"), "Release Notes");
      await tester.enterText(field("Description"), "Write the notes: from git");
      await tester.pump();
      expect(find.textContaining("Lowercase letters"), findsOneWidget);
      expect(edit().onPressed, isNull);

      await tester.enterText(field("Name"), "release-notes");
      await tester.pump();
      await tester.tap(find.text("Edit skill"));
      await settleIo(tester, least: 15);

      final dir = skillDirectory(app.config, "release-notes", project: "work");
      expect(find.byType(WorkspacePage), findsOneWidget);
      expect(find.text("SKILL.md"), findsOneWidget);
      final skillMd = Frontmatter.parse(
        File("$dir/SKILL.md").readAsStringSync(),
      );
      expect(
        (skillMd.name, skillMd.description),
        ("release-notes", "Write the notes: from git"),
      );
      // Read-only to anything else while open; the explorer's own write
      // gets through.
      expect(
        () => File("$dir/later.md").writeAsStringSync("x"),
        throwsA(isA<FileSystemException>()),
      );
      final guard = tester.widget<WorkspacePage>(find.byType(WorkspacePage));
      await io(
        tester,
        () => guard.writeGuard!(
          () => File("$dir/notes.md").writeAsString("draft"),
        ),
      );
      expect(File("$dir/notes.md").readAsStringSync(), "draft");

      // Left: the explorer is gone with the page it replaced, the skill
      // offered.
      await tester.binding.handlePopRoute();
      await settleIo(tester, least: 15);
      expect(find.byType(WorkspacePage), findsNothing);
      await scrollTo(tester, find.text("release-notes"));
      expect(find.text("release-notes"), findsOneWidget);

      // A second by the same name is refused.
      await scrollTo(tester, find.text("New skill"));
      await tester.tap(find.text("New skill"));
      await settleIo(tester);
      await tester.enterText(field("Name"), "release-notes");
      await tester.pump();
      expect(find.textContaining("already has a skill"), findsOneWidget);
    });

    testWidgets("a user project's page imports, without the destination "
        "combobox the global page carries", (tester) async {
      await io(tester, () => app.repo.createProject("work"));
      await pumpProjectPrompts(tester, app, CompletionKind.skill, "work");

      expect(find.text("Import skill"), findsOneWidget);
      expect(find.text("Install to"), findsNothing);
    });

    testWidgets("the global page keeps its import flow and its destination", (
      tester,
    ) async {
      await pumpSettings(tester, app, SettingsCategory.skills);
      expect(find.text("Import skill"), findsOneWidget);
      expect(find.byType(InstallDestination), findsOneWidget);
    });
  });

  group("the project's agents page", () {
    testWidgets("a project agent is written and edited in the project's "
        "directory; the default project's is badged, not editable", (
      tester,
    ) async {
      await io(tester, () => app.repo.createProject("work"));

      await pumpProjectPrompts(tester, app, CompletionKind.agent, "work");
      await reloadLibrary(tester, app, project: "work");

      // Reloaded, the library is the real sources: the bundled agents for
      // both projects, and none of the test's seed. The default project's
      // are inherited here.
      expect(find.byType(AgentsSettings), findsOneWidget);
      expect(find.text("general"), findsOneWidget);
      expect(find.text("Bundled"), findsNWidgets(3));
      expect(find.byIcon(Icons.edit_outlined), findsNothing);
      expect(find.text("Add agent"), findsOneWidget);

      await tester.tap(find.text("Add agent"));
      await settleIo(tester);

      await tester.enterText(find.byType(TextField).at(0), "tester");
      await tester.enterText(find.byType(TextField).at(1), "A test agent");
      await writePrompt(tester, "You test things.", label: "System prompt");
      await tester.tap(find.text("Save"));
      await settleIo(tester, least: 15);

      final file = File(
        "${app.config.promptsDir(CompletionKind.agent, project: "work")}/tester.md",
      );
      expect(file.existsSync(), isTrue);
      expect(file.readAsStringSync(), contains("You test things."));

      // Own rows edit and remove; removing takes the project's file only.
      expect(find.byIcon(Icons.edit_outlined), findsOneWidget);
      await tester.tap(find.byIcon(Icons.close));
      await settleIo(tester);
      await tester.tap(find.text("Remove"));
      await settleIo(tester, least: 15);
      expect(file.existsSync(), isFalse);
      // The default project's agents are untouched.
      final globalDir = Directory(app.config.promptsDir(CompletionKind.agent));
      expect(
        globalDir.existsSync() && globalDir.listSync().isNotEmpty,
        isFalse,
      );
    });
  });

  group("the built-in's pages", () {
    testWidgets("Byte Repair's page lists its bundled agent read-only", (
      tester,
    ) async {
      await pumpProjectPrompts(
        tester,
        app,
        CompletionKind.agent,
        "byte-repair",
      );
      await reloadLibrary(tester, app, project: "byte-repair");

      // Its own bundled agent, and the three defaults it inherits — all
      // bundled, all inert.
      expect(find.text("esbmc-verifier"), findsOneWidget);
      expect(find.text("Bundled"), findsNWidgets(4));
      expect(find.text("Inherited"), findsNothing);
      expect(find.text("Add agent"), findsNothing);
      expect(find.byIcon(Icons.edit_outlined), findsNothing);
      expect(find.byIcon(Icons.close), findsNothing);
    });

    testWidgets(
      "Byte Repair's skills page is read-only and has no destination",
      (tester) async {
        await pumpProjectPrompts(
          tester,
          app,
          CompletionKind.skill,
          "byte-repair",
        );
        await reloadLibrary(tester, app, project: "byte-repair");

        // The bundled presets the library serves every project — the
        // locally written skills, one badge each.
        await scrollTo(tester, find.text("artifact"));
        expect(find.text("artifact"), findsOneWidget);
        expect(find.text("Bundled"), findsWidgets);
        expect(find.text("Import skill"), findsNothing);
        expect(find.byType(InstallDestination), findsNothing);
        expect(find.byIcon(Icons.close), findsNothing);
      },
    );
  });

  group("isBundledPromptName", () {
    test("names the embedded presets, per kind and per project", () {
      expect(isBundledPromptName(CompletionKind.skill, "artifact"), isTrue);
      expect(
        isBundledPromptName(CompletionKind.skill, "esbmc-verifier"),
        isFalse,
      );
      expect(
        isBundledPromptName(
          CompletionKind.agent,
          "esbmc-verifier",
          project: "byte-repair",
        ),
        isTrue,
      );
      expect(
        isBundledPromptName(CompletionKind.agent, "esbmc-verifier"),
        isFalse,
      );
      expect(isBundledPromptName(CompletionKind.agent, "general"), isTrue);
      expect(isBundledPromptName(CompletionKind.skill, "review"), isFalse);
    });
  });
}
