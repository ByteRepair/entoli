import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:super_sliver_list/super_sliver_list.dart";
import "package:entoli_core/model/agent_backend.dart";
import "package:entoli_core/model/l10n/translation.dart" show Translations;
import "package:entoli_core/model/models.dart";
import "package:entoli_core/transcript/activity.dart"
    show activityCatalogProvider;
import "package:entoli_core/transcript/find.dart";
import "package:entoli_core/transcript/reader.dart" show ContainerReader;
import "package:entoli_core/view/chat/widgets/conversation_view.dart";
import "package:entoli_core/view/chat/widgets/message_bubble.dart";
import "package:entoli_app/app/chat/chat_providers.dart";
import "package:entoli_app/app/chat_session.dart";
import "package:entoli_app/ui/chat/chat_page.dart";
import "package:entoli_app/ui/chat/widgets/approval_banner.dart";
import "package:entoli_app/ui/chat/widgets/composer.dart";
import "package:entoli_app/ui/chat/widgets/find_bar.dart";
import "package:entoli_app/ui/selection.dart";

import "../../harness.dart";

void main() {
  late TestApp app;

  setUp(() => app = TestApp.create());
  tearDown(() => app.dispose());

  Future<String> seed(WidgetTester tester, List<String> said) =>
      io(tester, () async {
        final chat = await app.repo.createChat(title: "at home");
        final full = chat.copyWith(
          messages: [
            for (var i = 0; i < said.length; i++)
              Message(
                id: "m$i",
                role: i.isEven ? MessageRole.user : MessageRole.assistant,
                createdAt: DateTime(2026, 1, 1, 0, i),
                parts: [MessagePart.text(text: said[i])],
              ),
          ],
        );
        await app.writeChat(full, finished: true);
        return full.state.id;
      });

  Future<void> openChat(WidgetTester tester, String id) async {
    app.container.read(selectedChatIdProvider.notifier).select(id);
    await app.pump(tester, const ChatPage(), settle: false);
    await pumpUntil(tester, find.byType(Composer));
    await settleIo(tester);
  }

  Finder findField() => find.descendant(
    of: find.byType(FindBar),
    matching: find.byType(TextField),
  );

  ScrollPosition position(WidgetTester tester) => tester
      .widget<Scrollable>(find.byType(Scrollable).first)
      .controller!
      .position;

  Finder bubble(String id) =>
      find.byWidgetPredicate((w) => w is MessageBubble && w.message.id == id);

  testWidgets(
    "a query typed mid-chat starts at the first match below the top",
    (tester) async {
      useWindow(tester, const Size(1400, 900));
      final said = [
        for (var i = 0; i < 40; i++) i < 10 ? "filler $i" : "needle $i",
      ];
      final id = await seed(tester, said);
      await openChat(tester, id);

      // The view opens at the end; drag up into the middle of the chat.
      await tester.drag(find.byType(SuperListView), const Offset(0, 1400));
      await tester.pumpAndSettle();
      final view = tester.state<ConversationViewState>(
        find.byType(ConversationView),
      );
      final top = view.topMessageId!;
      final topIndex = int.parse(top.substring(1));

      await openFind(tester);
      await tester.enterText(findField(), "needle");
      await tester.pump();

      final chat = await io(tester, () => app.repo.openChat(id));
      final matches = findInChat(
        chat,
        "needle",
        catalog: app.container.read(activityCatalogProvider),
        reader: ContainerReader(app.container),
        drawn: DrawnMarkdown(),
        tr: Translations(),
      );
      final expected = matches.indexWhere(
        (m) => int.parse(m.messageId.substring(1)) >= topIndex,
      );
      expect(expected, greaterThan(0), reason: "top was $top");
      expect(find.text("${expected + 1}/30"), findsOneWidget);
    },
  );

  testWidgets("stepping scrolls the matched message into view", (tester) async {
    useWindow(tester, const Size(1400, 900));
    final said = [
      for (var i = 0; i < 40; i++)
        switch (i) {
          20 => "the needle one",
          35 => "the needle two",
          _ => "filler $i",
        },
    ];
    final id = await seed(tester, said);
    await openChat(tester, id);
    position(tester).jumpTo(0);
    await tester.pumpAndSettle();

    await openFind(tester);
    await tester.enterText(findField(), "needle");
    await tester.pump();
    await tester.pumpAndSettle();

    expect(bubble("m20"), findsOneWidget);
    expect(tester.getRect(bubble("m20")).top, inInclusiveRange(0, 900));

    await tester.tap(
      find.widgetWithIcon(IconButton, Icons.keyboard_arrow_down),
    );
    await tester.pump();
    await tester.pumpAndSettle();

    expect(bubble("m35"), findsOneWidget);
    expect(tester.getRect(bubble("m35")).top, inInclusiveRange(0, 900));
    expect(find.text("2/2"), findsOneWidget);
  });

  testWidgets("switching chats closes find", (tester) async {
    final first = await seed(tester, ["hello there"]);
    final second = await io(tester, () async {
      final chat = await app.repo.createChat(title: "other");
      final full = chat.copyWith(
        messages: [
          Message(
            id: "n0",
            role: MessageRole.user,
            createdAt: DateTime(2026, 1, 2),
            parts: const [MessagePart.text(text: "elsewhere")],
          ),
        ],
      );
      await app.writeChat(full, finished: true);
      return full.state.id;
    });
    await openChat(tester, first);
    await openFind(tester);
    await tester.enterText(findField(), "hello");
    await tester.pump();
    expect(find.byType(FindBar), findsOneWidget);

    app.container.read(selectedChatIdProvider.notifier).select(second);
    await tester.pump();
    await settleIo(tester);

    expect(find.byType(FindBar), findsNothing);
    expect(app.container.read(chatSessionProvider(second)).find.open, isFalse);
  });

  testWidgets("a turn ending keeps the pick and takes in what it said", (
    tester,
  ) async {
    final id = await seed(tester, ["needle here", "another"]);
    await openChat(tester, id);
    await openFind(tester);
    await tester.enterText(findField(), "needle");
    await tester.pump();
    expect(find.text("1/1"), findsOneWidget);

    app.backend.scriptedEvents = const [
      TextDelta("and needle again"),
      DoneEvent(),
    ];
    await io(tester, () => app.container.read(hostedChatOf(id)).send("more"));
    await settleIo(tester);

    expect(find.text("1/2"), findsOneWidget);
  });

  testWidgets("a failed turn is searched once it ends", (tester) async {
    final id = await seed(tester, ["filler"]);
    await openChat(tester, id);
    await openFind(tester);
    await tester.enterText(findField(), "refused");
    await tester.pump();
    expect(find.text("No matches"), findsOneWidget);

    // A reply that only carries an error says nothing in its text, so only
    // the turn ending tells find to look again.
    app.backend.scriptedEvents = const [
      ErrorEvent("the provider refused"),
      DoneEvent(),
    ];
    await io(tester, () => app.container.read(hostedChatOf(id)).send("more"));
    await settleIo(tester);

    expect(find.text("1/1"), findsOneWidget);
  });

  testWidgets("an approval stays on screen while find is open", (tester) async {
    await heldTurn(
      tester,
      app,
      event: const ApprovalRequestEvent(
        ToolApproval(id: "call-1", toolName: "bash", argumentsJson: "{}"),
      ),
      until: find.byType(ApprovalBanner),
    );

    await openFind(tester, settle: false);

    expect(find.byType(FindBar), findsOneWidget);
    expect(find.byType(ApprovalBanner), findsOneWidget);
  });
}
