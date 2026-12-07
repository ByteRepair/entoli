import "dart:io";

import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";

import "package:agent_chat/data/prompts/agent_pictures.dart"
    show readAgentPicture;
import "package:entoli_core/store/prompts/prompt_sources.dart" show promptTiers;
import "package:entoli_core/model/agent_definition.dart";
import "package:entoli_core/model/agent_face.dart";
import "package:entoli_core/model/bot_avatar/spec.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/prompt_library.dart";
import "package:entoli_core/model/project.dart" show localProject;
import "package:agent_chat/providers.dart";
import "package:entoli_core/view/widgets/agent_picture.dart";

import "../fakes.dart" show onePixelPng, testAttachment;
import "../harness.dart";
import "package:agent_chat/ui/settings/agent_view_page.dart";
import "package:agent_chat/ui/settings/settings_category.dart";

void main() {
  late TestApp app;

  setUp(() => app = TestApp.create());
  tearDown(() => app.dispose());

  // The bundled agents the default project ships: athena, explore and general. The
  // esbmc-verifier is byte-repair's alone, so it is not in the default library.
  const bundledAgents = ["athena", "explore", "general"];

  group("the agents settings page", () {
    testWidgets("lists the bundled agents and tags them Bundled", (
      tester,
    ) async {
      await pumpSettings(tester, app, SettingsCategory.agents);

      // The initial library is the test's, but the scan reads the real agents
      // directory (empty), so every agent is bundled from the library's side.
      // After the page's first scan completes, the bundled agents show their
      // tag. Reload to get the real bundled set rather than the test library's.
      await reloadLibrary(tester, app);

      for (final name in bundledAgents) {
        expect(find.text(name), findsOneWidget);
      }
      expect(find.text("Bundled"), findsNWidgets(bundledAgents.length));
      // The bundled rows lead with the picture slot: the person mark where no
      // picture is set.
      expect(
        find.byType(AgentPicture),
        findsAtLeastNWidgets(bundledAgents.length),
      );
    });

    testWidgets(
      "adding a user agent writes its file and picture, and shows it with edit and remove",
      (tester) async {
        await pumpSettings(tester, app, SettingsCategory.agents);
        await reloadLibrary(tester, app);

        await tester.tap(find.text("Add agent"));
        await settleIo(tester);
        await pickImage(tester, app, name: "photo.png");

        await tester.enterText(find.byType(TextField).at(0), "researcher");
        await tester.enterText(
          find.byType(TextField).at(1),
          "A research agent",
        );
        await writePrompt(
          tester,
          "You are a research agent.",
          label: "System prompt",
        );
        await tester.tap(find.text("Save"));
        await settleIo(tester, least: 15);

        // The file and the picture picked alongside it landed on disk.
        final dir = app.config.promptsDir(CompletionKind.agent);
        final file = File("$dir/researcher.md");
        expect(file.existsSync(), isTrue);
        expect(file.readAsStringSync(), contains("You are a research agent."));
        // Tools left at their defaults write no list.
        expect(file.readAsStringSync(), isNot(contains("tools:")));
        expect(File("$dir/researcher.png").readAsBytesSync(), onePixelPng);

        // The row shows the user agent with a remove button, not a Bundled tag.
        expect(find.text("researcher"), findsOneWidget);
        expect(find.byIcon(Icons.close), findsOneWidget);
        expect(find.byIcon(Icons.edit_outlined), findsOneWidget);
      },
    );

    testWidgets("the tool switches write the agent's list: a group's switch "
        "takes all of it, and the read-only shell replaces the full one", (
      tester,
    ) async {
      await pumpSettings(tester, app, SettingsCategory.agents);
      await reloadLibrary(tester, app);

      await tester.tap(find.text("Add agent"));
      await settleIo(tester);
      await tester.enterText(find.byType(TextField).at(0), "looker");
      await writePrompt(tester, "You look.", label: "System prompt");

      Future<void> flip(String label) async {
        final tile = find.widgetWithText(SwitchListTile, label);
        await tester.scrollUntilVisible(
          tile,
          200,
          scrollable: find.byType(Scrollable).last,
        );
        await tester.tap(tile);
        await tester.pump();
      }

      // The groups start folded: a tool's own switch is not there until
      // its group is opened.
      expect(
        find.widgetWithText(SwitchListTile, "bash(readonly)"),
        findsNothing,
      );
      await flip("Files");
      final expand = find.byTooltip("Expand Shell");
      await tester.ensureVisible(expand);
      await tester.tap(expand);
      await tester.pumpAndSettle();
      await flip("bash(readonly)");
      await tester.tap(find.text("Save"));
      await settleIo(tester, least: 15);

      final source = File(
        "${app.config.promptsDir(CompletionKind.agent)}/looker.md",
      ).readAsStringSync();
      final tools = AgentDefinition.of(
        PromptDocument.parse(CompletionKind.agent, "looker", source),
      ).tools!;
      expect(tools, contains("bash(readonly)"));
      expect(tools, contains("websearch"));
      expect(tools, isNot(contains("bash")));
      expect(tools.intersection({"read", "write", "edit"}), isEmpty);
    });

    testWidgets("a bundled agent opens read-only, its tools as it resolves", (
      tester,
    ) async {
      await pumpSettings(tester, app, SettingsCategory.agents);
      await reloadLibrary(tester, app);

      await tester.tap(find.text("athena"));
      await settleIo(tester);

      expect(find.byType(AgentViewPage), findsOneWidget);
      expect(find.text("Save"), findsNothing);

      final expand = find.byTooltip("Expand Shell");
      await tester.scrollUntilVisible(
        expand,
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.tap(expand);
      await tester.pumpAndSettle();

      SwitchListTile tile(String label) =>
          tester.widget(find.widgetWithText(SwitchListTile, label));
      // athena lists no tools, so each is at its own default.
      expect(tile("bash").value, isTrue);
      expect(tile("bash").onChanged, isNull);
      expect(tile("bash(readonly)").value, isFalse);
    });

    testWidgets("editing a user agent rewrites its file", (tester) async {
      // Seed a user agent on disk before the page opens, so its initial scan
      // finds it and draws the row with edit and remove. The writes are real
      // file I/O, so they go through `runAsync`.
      final file = File(
        "${app.config.promptsDir(CompletionKind.agent)}/researcher.md",
      );
      await io(tester, () async {
        await file.create(recursive: true);
        await file.writeAsString(
          "---\ndescription: Old desc\n---\n\nOld body.",
        );
      });

      await pumpSettings(tester, app, SettingsCategory.agents);
      await reloadLibrary(tester, app);

      await tester.tap(
        find.descendant(
          of: find.widgetWithText(ListTile, "researcher"),
          matching: find.byIcon(Icons.edit_outlined),
        ),
      );
      await settleIo(tester);

      // The editor is pre-filled with the agent's current contents. The name
      // field is first, and editable: editing it renames the agent.
      expect(
        tester.widget<TextField>(find.byType(TextField).at(0)).controller!.text,
        "researcher",
      );
      await tester.enterText(find.byType(TextField).at(1), "New desc");
      // The body is shown, not typed in: it is written on a page of its own.
      expect(find.text("Old body."), findsOneWidget);
      await writePrompt(tester, "New body.", label: "System prompt");
      expect(find.text("New body."), findsOneWidget);
      await tester.tap(find.text("Save"));
      await settleIo(tester, least: 15);

      expect(file.readAsStringSync(), contains("New body."));
      expect(file.readAsStringSync(), contains("New desc"));
    });

    testWidgets("renaming a user agent writes the new file and removes the "
        "old one, picture included", (tester) async {
      newFile(
        "${app.config.promptsDir(CompletionKind.agent)}/researcher.md",
        "---\ndescription: Old desc\n---\n\nOld body.",
      );
      newFileBytes(
        "${app.config.promptsDir(CompletionKind.agent)}/researcher.png",
        onePixelPng,
      );

      await pumpSettings(tester, app, SettingsCategory.agents);
      await reloadLibrary(tester, app);

      await tester.tap(
        find.descendant(
          of: find.widgetWithText(ListTile, "researcher"),
          matching: find.byIcon(Icons.edit_outlined),
        ),
      );
      await settleIo(tester);

      await tester.enterText(find.byType(TextField).at(0), "archivist");
      await tester.tap(find.text("Save"));
      await settleIo(tester, least: 15);

      final dir = app.config.promptsDir(CompletionKind.agent);
      expect(
        File("$dir/archivist.md").readAsStringSync(),
        contains("Old body."),
      );
      expect(File("$dir/researcher.md").existsSync(), isFalse);
      // The picture follows the name.
      expect(File("$dir/archivist.png").readAsBytesSync(), onePixelPng);
      expect(File("$dir/researcher.png").existsSync(), isFalse);
      // The list follows the rename.
      expect(find.text("archivist"), findsOneWidget);
      expect(find.text("researcher"), findsNothing);
    });

    testWidgets("renaming onto a taken name is refused in the editor", (
      tester,
    ) async {
      final dir = app.config.promptsDir(CompletionKind.agent);
      await io(tester, () async {
        for (final name in ["researcher", "archivist"]) {
          final file = File("$dir/$name.md");
          await file.create(recursive: true);
          await file.writeAsString("---\ndescription: desc\n---\n\nBody.");
        }
      });

      await pumpSettings(tester, app, SettingsCategory.agents);
      await reloadLibrary(tester, app);

      await tester.tap(
        find.descendant(
          of: find.widgetWithText(ListTile, "researcher"),
          matching: find.byIcon(Icons.edit_outlined),
        ),
      );
      await settleIo(tester);

      await tester.enterText(find.byType(TextField).at(0), "archivist");
      await tester.tap(find.text("Save"));
      await settleIo(tester);

      // Still on the editor with the error; no file was touched.
      expect(
        find.text("An agent with that name already exists."),
        findsOneWidget,
      );
      expect(File("$dir/researcher.md").readAsStringSync(), contains("Body."));
      expect(File("$dir/archivist.md").readAsStringSync(), contains("Body."));
    });

    testWidgets("deleting a user agent removes its file and its picture", (
      tester,
    ) async {
      final dir = app.config.promptsDir(CompletionKind.agent);
      newFile("$dir/researcher.md", "---\ndescription: desc\n---\n\nBody.");
      newFileBytes("$dir/researcher.png", onePixelPng);

      await pumpSettings(tester, app, SettingsCategory.agents);
      await reloadLibrary(tester, app);

      await tester.tap(
        find.descendant(
          of: find.widgetWithText(ListTile, "researcher"),
          matching: find.byIcon(Icons.close),
        ),
      );
      await settleIo(tester);

      // The confirm dialog.
      await tester.tap(find.text("Remove"));
      await settleIo(tester, least: 15);

      expect(File("$dir/researcher.md").existsSync(), isFalse);
      expect(File("$dir/researcher.png").existsSync(), isFalse);
    });

    testWidgets("a name that is not a file name is refused", (tester) async {
      await pumpSettings(tester, app, SettingsCategory.agents);
      await reloadLibrary(tester, app);

      await tester.tap(find.text("Add agent"));
      await settleIo(tester);

      await tester.enterText(find.byType(TextField).at(0), "../escape");
      await tester.tap(find.text("Save"));
      await settleIo(tester);

      // Still on the editor page with an error, and no file written.
      expect(find.textContaining("cannot be a file name"), findsOneWidget);
      expect(
        File(
          "${app.config.promptsDir(CompletionKind.agent)}/../escape.md",
        ).existsSync(),
        isFalse,
      );
    });

    testWidgets("a Bot Avatar chosen in the editor is written as "
        "<name>.avatar.json and takes the photo's place", (tester) async {
      useWindow(tester, const Size(480, 1500));
      final dir = app.config.promptsDir(CompletionKind.agent);
      newFile("$dir/researcher.md", "---\ndescription: desc\n---\n\nBody.");
      newFileBytes("$dir/researcher.png", onePixelPng);
      // The presets are an asset read, which wants a real clock to land.
      await tester.runAsync(
        () => app.container.read(botAvatarPresetsProvider.future),
      );

      await pumpSettings(tester, app, SettingsCategory.agents);
      await reloadLibrary(tester, app);
      await tester.tap(
        find.descendant(
          of: find.widgetWithText(ListTile, "researcher"),
          matching: find.byIcon(Icons.edit_outlined),
        ),
      );
      await settleIo(tester);

      // A live avatar never comes to rest, so from here it is frames.
      await openFaceMenu(tester);
      await tester.tap(find.text("Use Bot Avatar"));
      await frames(tester);
      await tester.tap(find.bySemanticsLabel("Ghost"));
      await frames(tester);
      await tester.tap(find.text("Use"));
      await frames(tester);
      expect(
        find.text("Ghost is set as the Bot Avatar on save."),
        findsOneWidget,
      );

      await tester.tap(find.text("Save"));
      await settleIo(tester, least: 15);

      final spec = BotAvatarSpec.decode(
        File("$dir/researcher.avatar.json").readAsStringSync(),
      );
      expect(spec?.definition.id, "ghost");
      expect(File("$dir/researcher.png").existsSync(), isFalse);
    });

    testWidgets("View Bot Avatars opens the avatars to look through, with "
        "nothing to use one for", (tester) async {
      useWindow(tester, const Size(480, 1500));
      await tester.runAsync(
        () => app.container.read(botAvatarPresetsProvider.future),
      );
      await pumpSettings(tester, app, SettingsCategory.agents);
      await reloadLibrary(tester, app);

      await tester.tap(find.text("View Bot Avatars"));
      await frames(tester);
      expect(find.text("Bot Avatars"), findsOneWidget);
      expect(find.bySemanticsLabel("Ghost"), findsWidgets);
      expect(find.text("Use"), findsNothing);
    });

    testWidgets("a pick that is not a .png is refused", (tester) async {
      final dir = app.config.promptsDir(CompletionKind.agent);
      newFile("$dir/researcher.md", "---\ndescription: desc\n---\n\nBody.");

      await pumpSettings(tester, app, SettingsCategory.agents);
      await reloadLibrary(tester, app);

      await tester.tap(
        find.descendant(
          of: find.widgetWithText(ListTile, "researcher"),
          matching: find.byIcon(Icons.edit_outlined),
        ),
      );
      await settleIo(tester);
      await pickImage(tester, app, name: "photo.jpg");

      // Still on the editor, nothing set, no file written.
      expect(find.textContaining("pick a PNG image"), findsOneWidget);
      expect(File("$dir/researcher.png").existsSync(), isFalse);
    });

    testWidgets("the editor shows the picture the agent already has, and "
        "removing it deletes the file", (tester) async {
      final dir = app.config.promptsDir(CompletionKind.agent);
      newFile("$dir/researcher.md", "---\ndescription: desc\n---\n\nBody.");
      newFileBytes("$dir/researcher.png", onePixelPng);

      await pumpSettings(tester, app, SettingsCategory.agents);
      await reloadLibrary(tester, app);

      await tester.tap(
        find.descendant(
          of: find.widgetWithText(ListTile, "researcher"),
          matching: find.byIcon(Icons.edit_outlined),
        ),
      );
      await settleIo(tester);

      // The editor shows what is on disk, with a way to take it off.
      expect(find.textContaining("is set on save"), findsNothing);
      expect(find.textContaining("No picture"), findsNothing);
      await openFaceMenu(tester);
      await tester.tap(find.text("Remove"));
      // A menu item runs its action once the menu has closed.
      await settleIo(tester);
      expect(find.text("The picture is removed on save."), findsOneWidget);

      await tester.tap(find.text("Save"));
      await settleIo(tester, least: 15);

      expect(File("$dir/researcher.png").existsSync(), isFalse);
    });

    testWidgets("saving without touching the picture leaves it alone", (
      tester,
    ) async {
      final dir = app.config.promptsDir(CompletionKind.agent);
      newFile("$dir/researcher.md", "---\ndescription: desc\n---\n\nBody.");
      newFileBytes("$dir/researcher.png", onePixelPng);

      await pumpSettings(tester, app, SettingsCategory.agents);
      await reloadLibrary(tester, app);

      await tester.tap(
        find.descendant(
          of: find.widgetWithText(ListTile, "researcher"),
          matching: find.byIcon(Icons.edit_outlined),
        ),
      );
      await settleIo(tester);
      expect(find.textContaining("is set on save"), findsNothing);

      await tester.tap(find.text("Save"));
      await settleIo(tester, least: 15);

      expect(File("$dir/researcher.png").readAsBytesSync(), onePixelPng);
    });

    testWidgets("an inherited picture shows on the row, not in this "
        "project's editor", (tester) async {
      // The default project holds the picture; the agent list here shows the
      // tiers' answer, the editor only what this directory has to edit.
      await io(tester, () => app.repo.createProject("work"));
      final defaults = app.config.promptsDir(
        CompletionKind.agent,
        project: "default",
      );
      newFileBytes("$defaults/researcher.png", onePixelPng);
      newFile(
        "${app.config.promptsDir(CompletionKind.agent, project: "work")}/researcher.md",
        "---\ndescription: desc\n---\n\nBody.",
      );

      await pumpProjectPrompts(tester, app, CompletionKind.agent, "work");
      await reloadLibrary(tester, app, project: "work");

      // The row's circle resolves the tiers and shows what was inherited.
      await tester.runAsync(() async {
        final face = await readAgentPicture(
          app.config,
          "researcher",
          promptTiers(project: "work", config: app.config),
        );
        expect((face! as AgentPhoto).bytes, onePixelPng);
      });
      await settleIo(tester);

      await tester.tap(
        find.descendant(
          of: find.widgetWithText(ListTile, "researcher"),
          matching: find.byIcon(Icons.edit_outlined),
        ),
      );
      await settleIo(tester);

      // The editor shows this project's directory — nothing in it yet.
      expect(find.textContaining("No picture"), findsOneWidget);
      expect(find.textContaining("is set on save"), findsNothing);
    });

    testWidgets("an agent added and removed on the global page reaches the "
        "other projects' @ menus", (tester) async {
      // No manual reload after the save: the reload the page does itself is
      // what is under test. A My Team chat's menu reads its own project's
      // library, whose default rung is the directory the global page wrote.
      await pumpSettings(tester, app, SettingsCategory.agents);
      await reloadLibrary(tester, app);

      await tester.tap(find.text("Add agent"));
      await settleIo(tester);
      await tester.enterText(find.byType(TextField).at(0), "researcher");
      await tester.enterText(find.byType(TextField).at(1), "A research agent");
      await writePrompt(
        tester,
        "You are a research agent.",
        label: "System prompt",
      );
      await tester.tap(find.text("Save"));
      await settleIo(tester, least: 15);

      expect(
        app.container
            .read(
              completionsProvider((
                project: localProject("my-team"),
                kind: CompletionKind.agent,
              )),
            )
            .map((option) => option.name),
        contains("researcher"),
      );

      // Removing it reaches the menus the same way, the page's own reload
      // again the witness.
      await tester.tap(
        find.descendant(
          of: find.widgetWithText(ListTile, "researcher"),
          matching: find.byIcon(Icons.close),
        ),
      );
      await settleIo(tester);
      await tester.tap(find.text("Remove"));
      await settleIo(tester, least: 15);

      expect(
        app.container
            .read(
              completionsProvider((
                project: localProject("my-team"),
                kind: CompletionKind.agent,
              )),
            )
            .map((option) => option.name),
        isNot(contains("researcher")),
      );
    });

    testWidgets("a picture picked on the global page reaches the other "
        "projects' avatars", (tester) async {
      await pumpSettings(tester, app, SettingsCategory.agents);
      await reloadLibrary(tester, app);

      // Hold the member a My Team chat's avatar reads from across the save,
      // so the answer under it is the save's doing and not a fresh read.
      final hold = app.container.listen(
        agentPictureProvider((project: "my-team", name: "scout")),
        (_, _) {},
      );
      addTearDown(hold.close);
      expect(
        await tester.runAsync(
          () => app.container.read(
            agentPictureProvider((project: "my-team", name: "scout")).future,
          ),
        ),
        isNull,
      );

      await tester.tap(find.text("Add agent"));
      await settleIo(tester);
      await pickImage(tester, app, name: "photo.png");
      await tester.enterText(find.byType(TextField).at(0), "scout");
      await tester.enterText(find.byType(TextField).at(1), "A scout.");
      await writePrompt(tester, "You are a scout.", label: "System prompt");
      await tester.tap(find.text("Save"));
      await settleIo(tester, least: 15);

      expect(
        await tester.runAsync(
          () => app.container.read(
            agentPictureProvider((project: "my-team", name: "scout")).future,
          ),
        ),
        isA<AgentPhoto>().having((f) => f.bytes, "bytes", onePixelPng),
      );
    });

    testWidgets("adding an agent on a project's own page reaches that "
        "project's @ menu", (tester) async {
      // One project's directory is one project's tier rung, so the reload a
      // project page does is enough — pinned here so it stays that way.
      await io(tester, () => app.repo.createProject("work"));
      await pumpProjectPrompts(tester, app, CompletionKind.agent, "work");
      await reloadLibrary(tester, app, project: "work");

      await tester.tap(find.text("Add agent"));
      await settleIo(tester);
      await tester.enterText(find.byType(TextField).at(0), "tester");
      await tester.enterText(find.byType(TextField).at(1), "A test agent");
      await writePrompt(tester, "You test things.", label: "System prompt");
      await tester.tap(find.text("Save"));
      await settleIo(tester, least: 15);

      expect(
        app.container
            .read(
              completionsProvider((
                project: localProject("work"),
                kind: CompletionKind.agent,
              )),
            )
            .map((option) => option.name),
        contains("tester"),
      );
    });
  });

  group("saving from the editor", () {
    testWidgets("adding under a name already installed asks to replace it", (
      tester,
    ) async {
      final dir = app.config.promptsDir(CompletionKind.agent);
      newFile("$dir/researcher.md", "---\ndescription: Old\n---\n\nOld body.");
      await pumpSettings(tester, app, SettingsCategory.agents);
      await reloadLibrary(tester, app);

      await tester.tap(find.text("Add agent"));
      await settleIo(tester);
      await tester.enterText(find.byType(TextField).at(0), "researcher");
      await writePrompt(tester, "New body.", label: "System prompt");
      await tester.tap(find.text("Save"));
      await settleIo(tester);

      expect(find.text("Replace researcher?"), findsOneWidget);
      await tester.tap(find.text("Replace"));
      await settleIo(tester, least: 15);
      expect(
        File("$dir/researcher.md").readAsStringSync(),
        contains("New body."),
      );
      expect(find.text("Saved researcher."), findsOneWidget);
    });

    testWidgets("an agent with no system prompt is not saved", (tester) async {
      await pumpSettings(tester, app, SettingsCategory.agents);
      await reloadLibrary(tester, app);

      await tester.tap(find.text("Add agent"));
      await settleIo(tester);
      await tester.enterText(find.byType(TextField).at(0), "empty");
      await tester.tap(find.text("Save"));
      await settleIo(tester);

      expect(find.text("Write the system prompt first."), findsOneWidget);
      expect(
        File(
          "${app.config.promptsDir(CompletionKind.agent)}/empty.md",
        ).existsSync(),
        isFalse,
      );
    });
  });
}

/// Simulate a picture pick: the editor's chooser is `FilePicker`, which
/// the harness fakes, so scripting the answer and tapping the picture is the
/// whole of it — the pick carries [onePixelPng] under [name].
Future<void> pickImage(
  WidgetTester tester,
  TestApp app, {
  required String name,
}) async {
  app.chooser.scriptedAttachments = [
    testAttachment(name, mimeType: "image/png", bytes: onePixelPng),
  ];
  addTearDown(() => app.chooser.scriptedAttachments = const []);
  await openFaceMenu(tester);
  await tester.tap(find.text("Upload photo"));
  await tester.pump();
  await settleIo(tester);
}

/// The picture itself is the tap target — it opens the menu of an upload, a
/// Bot Avatar, and a remove where there is something to remove.
Future<void> openFaceMenu(WidgetTester tester) async {
  await tester.tap(find.byTooltip("Change the profile picture"));
  // The menu is a route: its entries take a tap once it has come in.
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

/// Seeding a directory before any widget is pumped needs no runAsync; these
/// are the test body's own synchronous writes.
void newFile(String path, String text) {
  final file = File(path);
  file.createSync(recursive: true);
  file.writeAsStringSync(text);
}

void newFileBytes(String path, List<int> bytes) {
  final file = File(path);
  file.createSync(recursive: true);
  file.writeAsBytesSync(bytes);
}
