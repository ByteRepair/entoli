import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/app_data.dart";
import "package:entoli_core/model/chat_meta.dart";
import "package:entoli_core/model/chat_repository.dart" show RemoteChats;
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/settings/origin.dart";
import "package:entoli_core/model/settings/setting.dart";
import "package:entoli_core/model/room/room_state.dart" show ChatViewState;
import "package:entoli_core/view/edition.dart" show Edition;
import "package:entoli_app/data/sync/sync_hub.dart" show RemoteChatEntry;
import "package:entoli_app/providers.dart" hide RemoteChats;
import "package:entoli_app/ui/chat/context_page.dart";

import "../harness.dart";

void main() {
  late TestApp app;

  setUp(() => app = TestApp.create());
  tearDown(() => app.dispose());

  Message reply(String id, ContextUsage context, {String? author}) => Message(
    id: id,
    role: MessageRole.assistant,
    createdAt: DateTime.utc(2026),
    author: author,
    context: context,
  );

  testWidgets("a card per participant, with what fills their window", (
    tester,
  ) async {
    final chat = await io(tester, () => app.seedChat());
    await io(
      tester,
      () => app.writeChat(
        chat.copyWith(
          messages: [
            reply(
              "a1",
              const ContextUsage(
                system: 4000,
                tools: 6000,
                profile: 200,
                instructions: 3000,
                chat: 20000,
              ),
            ),
            reply(
              "a2",
              const ContextUsage(system: 100, tools: 100, profile: 0, chat: 50),
              author: "@reviewer",
            ),
          ],
        ),
      ),
    );
    await app.pump(tester, ContextPage(chatId: chat.state.id));
    await pumpUntil(tester, find.text("@reviewer"));

    expect(find.byType(Card), findsNWidgets(2));
    final names = tester
        .widgetList<Text>(find.textContaining(RegExp("^@")))
        .map((t) => t.data);
    expect(names, ["@athena", "@reviewer"]);
    // One bar each, its parts laid end to end and named under it.
    expect(find.text("Instructions"), findsNWidgets(2));
    expect(find.text("3K"), findsOneWidget);
    expect(find.text("Auto-compact 90%"), findsNWidgets(2));
    expect(find.byTooltip("Instructions: 3K tokens"), findsOneWidget);
    expect(find.textContaining("four characters a token"), findsOneWidget);
    expect(find.byIcon(Icons.warning_amber_rounded), findsNothing);
  });

  testWidgets("nothing measured says so", (tester) async {
    final chat = await io(tester, () => app.seedChat());
    await app.pump(tester, ContextPage(chatId: chat.state.id));

    expect(find.text("Nothing measured yet"), findsOneWidget);
    expect(find.byType(Card), findsNothing);
  });

  group("a mirrored chat", () {
    const chatId = "remote-1";
    final state = ChatState(
      id: chatId,
      title: "On the desktop",
      createdAt: DateTime.utc(2026, 1, 1),
      updatedAt: DateTime.utc(2026, 1, 2),
    );
    final chat = Chat(
      state: state,
      messages: [
        Message(
          id: "m1",
          role: MessageRole.user,
          createdAt: DateTime.utc(2026, 1, 1),
          parts: [TextPart(text: "said at home")],
        ),
        reply(
          "r1",
          const ContextUsage(
            system: 1000,
            tools: 0,
            profile: 0,
            instructions: 0,
            chat: 1000,
          ),
          author: "@athena",
        ),
      ],
    );

    TestApp mirrored() => TestApp.create(
      remotes: [
        RemoteChatEntry(
          chatId: chatId,
          deviceId: "device-1",
          deviceName: "Desktop",
          state: state,
          online: true,
        ),
      ],
      mirrors: {chatId: ChatViewState(chat: chat)},
    );

    /// What the home device holds in the copy this one keeps of its settings.
    Future<void> homeHolds(Map<Setting, Object?> values) => app.container
        .read(appDataProvider)
        .writeAll(
          SettingsOrigin.device("device-1"),
          DataNamespaces.settings,
          values,
        );

    /// The repository, told whose chat this is: what the hub answers in the
    /// app. Its reads still go to the store the test seeded.
    void runsOnHome() => app.repo.remote = _RunsOn("device-1");

    testWidgets("shows its home device's Total Context, not this one's", (
      tester,
    ) async {
      app.dispose();
      app = mirrored();
      runsOnHome();
      await io(tester, () => homeHolds({SettingKeys.totalContext: 1000000}));
      await app.pump(tester, const ContextPage(chatId: chatId));
      await pumpUntil(tester, find.byType(Card));

      // This device's is the 400K default, and its own says so.
      expect(app.container.read(appSettingsProvider).totalContext, 400000);
      expect(find.textContaining("/ 1M"), findsOneWidget);
      expect(find.textContaining("/ 400K"), findsNothing);
    });

    testWidgets("reads the window from there, and this device the other way", (
      tester,
    ) async {
      app.dispose();
      app = mirrored();
      runsOnHome();
      // The home device at the default, this one set to 1M.
      await io(
        tester,
        () => app.container
            .read(appSettingsProvider.notifier)
            .edit((s) => s.totalContext = 1000000),
      );
      await app.pump(tester, const ContextPage(chatId: chatId));
      await pumpUntil(tester, find.byType(Card));

      expect(find.textContaining("/ 400K"), findsOneWidget);
      expect(find.textContaining("/ 1M"), findsNothing);
    });

    testWidgets("the threshold is its home device's", (tester) async {
      app.dispose();
      app = mirrored();
      runsOnHome();
      await io(tester, () => homeHolds({SettingKeys.autoCompact: false}));
      await app.pump(tester, const ContextPage(chatId: chatId));
      await pumpUntil(tester, find.byType(Card));

      expect(find.textContaining("Auto-compact"), findsNothing);
    });

    testWidgets(
      "a home device that is away still answers with its last value",
      (tester) async {
        app.dispose();
        app = mirrored();
        runsOnHome();
        await io(tester, () async {
          await homeHolds({
            SettingKeys.totalContext: 1000000,
            SettingKeys.autoCompactPercent: 50,
          });
          // It was here, and then it was not.
          final data = app.container.read(appDataProvider);
          data.connect("device-1");
          data.disconnect("device-1");
        });
        await app.pump(tester, const ContextPage(chatId: chatId));
        await pumpUntil(tester, find.byType(Card));

        expect(find.textContaining("/ 1M"), findsOneWidget);
        expect(find.textContaining("Auto-compact 50%"), findsOneWidget);
        expect(find.textContaining("/ 400K"), findsNothing);
      },
    );
  });

  testWidgets("a card warns about a large instruction file", (tester) async {
    final chat = await io(tester, () => app.seedChat());
    await io(
      tester,
      () => app.writeChat(
        chat.copyWith(
          messages: [
            reply(
              "a1",
              const ContextUsage(
                system: 4000,
                tools: 6000,
                profile: 200,
                instructions: 3000,
                largeInstructions: [
                  InstructionRef(
                    path: "/ws/AGENTS.md",
                    kind: InstructionKind.project,
                    chars: 50000,
                  ),
                ],
                chat: 20000,
              ),
            ),
          ],
        ),
      ),
    );
    await app.pump(tester, ContextPage(chatId: chat.state.id));
    await pumpUntil(tester, find.text("@athena"));

    final text = find.text(
      "AGENTS.md is large (50K characters) and fills context on every "
      "request. Consider trimming it.",
    );
    expect(text, findsOneWidget);
    expect(find.text("/ws/AGENTS.md"), findsOneWidget);
    final label = tester.widget<Text>(text);
    expect(label.style?.color, Edition.of(tester.element(text)).warning);
    expect(find.byIcon(Icons.warning_amber_rounded), findsOneWidget);
  });
}

/// A chat told to run on another device, with no mirror of its own here.
class _RunsOn extends Fake implements RemoteChats {
  _RunsOn(this.home);

  final String home;

  @override
  String? homeOf(String chatId) => home;

  @override
  ChatState? stateOf(String chatId) => null;

  @override
  Chat? chatOf(String chatId) => null;

  @override
  ChatMeta? metaOf(String chatId) => null;
}
