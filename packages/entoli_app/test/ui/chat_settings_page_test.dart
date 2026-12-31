import "dart:io";

import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/view/widgets/drawer_route.dart";
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/chat_meta.dart";
import "package:entoli_core/model/confinement.dart";
import "package:entoli_core/model/conversation_ref.dart";
import "package:entoli_core/model/permission.dart";
import "package:entoli_core/model/project_settings.dart";
import "package:entoli_core/model/settings/address.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/settings/origin.dart";
import "package:entoli_core/model/tristate.dart";
import "package:entoli_app/providers.dart";
import "package:entoli_app/ui/chat/chat_settings_page.dart";
import "package:entoli_app/ui/chat/context_page.dart";
import "package:entoli_app/ui/widgets/thinking_slider.dart";
import "package:entoli_core/view/workspace/workspace_page.dart";

import "../fakes.dart";
import "../harness.dart";
import "../tracked_disk.dart";

void main() {
  late TestApp app;

  setUp(() => app = TestApp.create(hostConfinement: Confinement.landlock));
  tearDown(() => app.dispose());

  /// Opened over a host page, as the chat's title bar opens it, so leaving
  /// it has somewhere to go.
  Future<void> host(
    WidgetTester tester,
    void Function(BuildContext) open,
  ) async {
    useWindow(tester, const Size(800, 2000));
    await app.pump(
      tester,
      Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => open(context),
            child: const Text("host"),
          ),
        ),
      ),
    );
    await tester.tap(find.text("host"));
    await settleIo(tester);
  }

  Future<void> open(WidgetTester tester, String id) =>
      host(tester, (context) => openChatSettings(context, id));

  Future<String> seed(
    WidgetTester tester, {
    bool pinned = false,
    String? project,
  }) => io(tester, () async {
    final chat = await app.repo.createChat(title: "chat", project: project);
    if (pinned) await app.repo.saveState(chat.state.copyWith(pinned: true));
    return chat.state.id;
  });

  final saveButton = find.widgetWithText(FilledButton, "Save");

  Switch memorySwitch(WidgetTester tester) =>
      switchOn(tester, settingSwitch("Project memory"));

  Future<void> save(WidgetTester tester) async {
    await tester.tap(saveButton);
    await settleIo(tester);
  }

  Future<ChatMeta> saved(WidgetTester tester, String id) =>
      io(tester, () => app.savedMeta(id));

  testWidgets("keeping out of memory stores the off, and on stores nothing", (
    tester,
  ) async {
    final id = await seed(tester);
    await open(tester, id);
    expect(enabled(tester, saveButton), isFalse);
    await tester.tap(find.text("Project memory"));
    await tester.pump();
    expect(enabled(tester, saveButton), isTrue);
    await save(tester);
    expect((await saved(tester, id)).memoryOff, isTrue);
    expect(find.byType(ChatSettingsPage), findsOneWidget);
    expect(find.text("Chat settings saved."), findsOneWidget);
    expect(enabled(tester, saveButton), isFalse);

    await tester.tap(find.text("Project memory"));
    await tester.pump();
    await save(tester);
    expect((await saved(tester, id)).memoryOff, isNull);
  });

  testWidgets("a project that keeps no memories says so and takes nothing", (
    tester,
  ) async {
    await open(tester, await seed(tester, project: "anonymous"));
    expect(find.text("This project keeps no memories."), findsOneWidget);
    final memory = switchOn(tester, settingSwitch("Project memory"));
    expect(memory.value, isFalse);
    expect(memory.onChanged, isNull);
  });

  testWidgets("memory off above the chat says where, and takes nothing", (
    tester,
  ) async {
    await io(tester, () async {
      await app.repo.createProject("work");
      await app.seedProjectSettings(
        ProjectSettings(memory: Tristate.off),
        project: "work",
      );
    });
    await open(tester, await seed(tester, project: "work"));
    expect(
      find.text("Project memory is off in this project's settings."),
      findsOneWidget,
    );
    expect(memorySwitch(tester).onChanged, isNull);
  });

  testWidgets("keep memories off in Settings says so on every chat", (
    tester,
  ) async {
    app.seedSettings(AppSettings(autoMemory: false));
    await open(tester, await seed(tester));
    expect(
      find.text("Keep memories is off in Settings > Memory."),
      findsOneWidget,
    );
    final memory = memorySwitch(tester);
    expect((memory.value, memory.onChanged), (false, null));
  });

  testWidgets("a host that enforces no sandbox offers a chat no switch", (
    tester,
  ) async {
    app.dispose();
    app = TestApp.create();
    await open(tester, await seed(tester));
    expect(settingSwitch("Sandbox"), findsNothing);
  });

  testWidgets("a chat can turn the sandbox off for itself, and only that", (
    tester,
  ) async {
    final id = await seed(tester);
    await open(tester, id);
    expect(settingSwitch("Sandbox"), findsOneWidget);
    // The folders granted beside the workspaces are a project's to set.
    expect(find.text("System temp folders"), findsNothing);

    await tester.tap(settingSwitch("Sandbox"));
    await tester.pump();
    expect(
      find.text("Off: this chat's commands write wherever you can."),
      findsOneWidget,
    );
    await save(tester);
    expect((await saved(tester, id)).sandbox, isFalse);
  });

  testWidgets("a chat's rules can grant the network", (tester) async {
    final id = await seed(tester);
    await open(tester, id);
    await scrollTo(tester, find.text("Add rule"));
    await tester.tap(find.text("Add rule"));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextField, "Command"),
      "git push *",
    );
    await tester.pump();
    await tester.ensureVisible(find.text("Network access"));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Network access"));
    await tester.pump();
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithText(FilledButton, "Save"),
      ),
    );
    await tester.pumpAndSettle();
    await save(tester);

    final meta = await saved(tester, id);
    expect(meta.permissions.single.pattern, "git push *");
    expect(meta.permissions.single.decision, PermissionDecision.allow);
    expect(meta.permissions.single.network, isTrue);
    expect(find.textContaining("Network access"), findsOneWidget);
  });

  testWidgets("a chat's model resets to the global default, not a provider's", (
    tester,
  ) async {
    await io(
      tester,
      () => app.seedSettings(
        AppSettings(
          llmProviders: const [testProvider],
          defaultProviderId: testProviderId,
          defaultModelId: "qwen-2.5",
        ),
      ),
    );
    final id = await seed(tester);
    await io(
      tester,
      () => app.repo.saveMeta(
        id,
        ChatMeta(provider: testProviderId, model: "claude-sonnet-4"),
      ),
    );
    await open(tester, id);

    await tester.tap(find.byTooltip("Reset to Default (qwen-2.5)"));
    await tester.pump();
    await save(tester);

    final meta = await saved(tester, id);
    expect((meta.provider, meta.model), (null, null));
  });

  testWidgets("a chat's model that is not here reads as Default", (
    tester,
  ) async {
    await io(
      tester,
      () => app.seedSettings(
        AppSettings(
          llmProviders: const [testProvider],
          defaultProviderId: testProviderId,
          defaultModelId: "qwen-2.5",
        ),
      ),
    );
    final id = await seed(tester);
    await io(
      tester,
      () => app.repo.saveMeta(id, ChatMeta(provider: "removed", model: "x")),
    );
    await open(tester, id);

    expect(find.text("Default (qwen-2.5)"), findsWidgets);
    expect(find.text("x"), findsNothing);
    await io(
      tester,
      () => app.repo
          .sendPrompt(
            participant: "athena",
            ConversationRef.chat(id),
            userMessage("hi"),
          )
          .toList(),
    );
    final sent = app.backend.prompts.single.settings;
    expect((sent.provider, sent.model), (testProviderId, "qwen-2.5"));
  });

  testWidgets("running commands is the LLMs page's, at the chat's level", (
    tester,
  ) async {
    await open(tester, await seed(tester));
    expect(find.text("Running commands"), findsOneWidget);
    expect(find.textContaining("Default ("), findsWidgets);
  });

  testWidgets("a pinned chat says so over how long it lives, drawn dead", (
    tester,
  ) async {
    await open(tester, await seed(tester, pinned: true));
    expect(
      find.text("This chat is pinned and cannot be temporary."),
      findsOneWidget,
    );
    final field = find.ancestor(
      of: find.text("Delete after"),
      matching: find.byType(Column),
    );
    expect(
      tester
          .widget<DropdownButton>(
            find.descendant(
              of: field.first,
              matching: find.byWidgetPredicate((w) => w is DropdownButton),
            ),
          )
          .onChanged,
      isNull,
    );
  });

  testWidgets("an unpinned chat picks how long it lives", (tester) async {
    await open(tester, await seed(tester));
    expect(find.text("Delete after"), findsOneWidget);
    expect(
      find.text("This chat is pinned and cannot be temporary."),
      findsNothing,
    );
  });

  testWidgets("leaving with a change asks first, and without one does not", (
    tester,
  ) async {
    final id = await seed(tester);
    await open(tester, id);
    await tester.tap(find.byType(CloseButton));
    await settleIo(tester);
    expect(find.byType(ChatSettingsPage), findsNothing);

    await tester.tap(find.text("host"));
    await settleIo(tester);
    await tester.tap(find.text("Project memory"));
    await tester.pump();
    await tester.tapAt(const Offset(10, 300));
    await tester.pumpAndSettle();
    expect(find.text("Discard"), findsOneWidget);
    await tester.tap(find.text("Discard"));
    await settleIo(tester);
    expect(find.byType(ChatSettingsPage), findsNothing);
    expect((await saved(tester, id)).memoryOff, isNull);
  });

  testWidgets("the context and the workspace open from their rows", (
    tester,
  ) async {
    await open(tester, await seed(tester));
    await tester.tap(find.text("Context"));
    await settleIo(tester);
    expect(find.byType(ContextPage), findsOneWidget);
    expect(
      ModalRoute.of(tester.element(find.byType(ContextPage))),
      isA<DrawerRoute<void>>(),
    );
    await tester.pageBack();
    await settleIo(tester);

    await tester.tap(find.text("Chat workspace"));
    await settleIo(tester);
    expect(find.byType(WorkspacePage), findsOneWidget);
  });

  testWidgets("Delete takes the chat away, with no state.json to read", (
    tester,
  ) async {
    final id = await seed(tester);
    File(app.config.stateFile(id)).deleteSync();
    await open(tester, id);

    await tester.tap(find.text("Delete Chat"));
    await tester.pumpAndSettle();
    expect(find.text("Delete chat?"), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text("Delete"),
      ),
    );
    await settleIo(tester);

    expect(find.byType(ChatSettingsPage), findsNothing);
    expect(find.text("host"), findsOneWidget);
    expect(Directory(app.config.chatDir(id)).existsSync(), isFalse);
  });

  testWidgets("a save that fails says so and leaves Save to try again", (
    tester,
  ) async {
    final id = await seed(tester);
    await open(tester, id);
    await tester.tap(find.text("Project memory"));
    await tester.pump();

    TrackedDisk.refuseWriteTo = "meta.json";
    addTearDown(() => TrackedDisk.refuseWriteTo = null);
    await save(tester);
    expect(find.textContaining("That did not work"), findsOneWidget);
    expect(find.byType(ChatSettingsPage), findsOneWidget);
    expect(enabled(tester, saveButton), isTrue);
    // What did not land is not what the chat reads either.
    expect((await saved(tester, id)).memoryOff, isNull);

    await save(tester);
    expect(find.text("Chat settings saved."), findsOneWidget);
    expect((await saved(tester, id)).memoryOff, isTrue);
  });

  testWidgets("a new chat's settings hand back the draft on Save", (
    tester,
  ) async {
    final initial = ChatMeta();
    ChatMeta? kept;
    await host(
      tester,
      (context) => openNewChatSettings(
        context,
        initial: initial,
        project: null,
        origin: SettingsOrigin.here,
        onSave: (meta) => kept = meta,
      ),
    );
    // What a chat on disk has and this one does not.
    expect(find.text("Chat ID"), findsNothing);
    expect(find.text("Delete Chat"), findsNothing);

    await tester.tap(settingSwitch("Sandbox"));
    await tester.pump();
    await save(tester);

    expect(kept?.sandbox, isFalse);
    expect(initial.sandbox, isNull);
    expect(find.byType(NewChatSettingsPage), findsNothing);
  });

  testWidgets("a new chat on a paired device's project is that device's", (
    tester,
  ) async {
    // That device thinks high, this one low.
    await io(
      tester,
      () => app.container
          .read(appSettingsProvider.notifier)
          .setReasoningEffort(ReasoningEffort.low),
    );
    await io(
      tester,
      () => app.container
          .read(appDataProvider)
          .update(
            SettingAddress.app(SettingsOrigin.device("d1")),
            change: (doc) =>
                doc.setAll({SettingKeys.reasoningEffort: ReasoningEffort.high}),
          ),
    );
    ChatMeta? kept;
    await host(
      tester,
      (context) => openNewChatSettings(
        context,
        initial: ChatMeta(),
        project: null,
        origin: SettingsOrigin.device("d1"),
        onSave: (meta) => kept = meta,
      ),
    );

    expect(
      tester
          .widget<ThinkingSlider<ReasoningEffort>>(
            find.byType(ThinkingSlider<ReasoningEffort>),
          )
          .value,
      ReasoningEffort.high,
    );
    // Running commands is that device's own: drawn, not changeable here.
    await scrollTo(tester, find.text("Running commands"));
    expect(
      tester
          .widget<DropdownButtonFormField<ApproveMode?>>(
            find.byType(DropdownButtonFormField<ApproveMode?>),
          )
          .onChanged,
      isNull,
    );

    // What the page changes is the meta the chat is made with there.
    await scrollTo(tester, find.text("Project memory"));
    await tester.tap(find.text("Project memory"));
    await tester.pump();
    await save(tester);
    expect(kept?.memoryOff, isTrue);
    expect(
      app.container.read(appSettingsProvider).reasoningEffort,
      ReasoningEffort.low,
    );
  });
}
