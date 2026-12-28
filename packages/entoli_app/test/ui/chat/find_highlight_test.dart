import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/view/chat/widgets/find_highlight.dart";
import "package:entoli_core/view/chat/widgets/message_bubble.dart";
import "package:entoli_app/ui/chat/chat_page.dart";
import "package:entoli_app/ui/chat/widgets/composer.dart";
import "package:entoli_app/ui/chat/widgets/find_bar.dart";
import "package:entoli_app/ui/selection.dart";

import "../../harness.dart";

void main() {
  late TestApp app;

  setUp(() => app = TestApp.create());
  tearDown(() => app.dispose());

  const reply =
      "first widget and second widget\n\n"
      "**bold widget**\n\n"
      "```dart\nfinal widget = 1;\n```\n";

  Future<String> seed(WidgetTester tester) => io(tester, () async {
    final chat = await app.repo.createChat(title: "at home");
    final full = chat.copyWith(
      messages: [
        Message(
          id: "m0",
          role: MessageRole.user,
          createdAt: DateTime(2026, 1, 1, 0, 0),
          parts: const [MessagePart.text(text: "hello there")],
        ),
        Message(
          id: "m1",
          role: MessageRole.assistant,
          createdAt: DateTime(2026, 1, 1, 0, 1),
          parts: const [MessagePart.text(text: reply)],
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

  Finder bubble(String id) =>
      find.byWidgetPredicate((w) => w is MessageBubble && w.message.id == id);

  Future<RenderFindHighlight> replyHighlights(
    WidgetTester tester,
    String id,
  ) async {
    final finder = find.descendant(
      of: bubble(id),
      matching: find.byType(FindHighlight),
    );
    expect(finder, findsOneWidget);
    return tester.renderObject<RenderFindHighlight>(finder);
  }

  Future<void> openFind(WidgetTester tester) async {
    await tester.tap(find.byTooltip("Find in conversation"));
    await tester.pump();
    await tester.pump();
    await settleIo(tester);
  }

  testWidgets("every occurrence is boxed, and the picked one emphasised", (
    tester,
  ) async {
    useWindow(tester, const Size(1400, 900));
    final id = await seed(tester);
    await openChat(tester, id);
    await openFind(tester);
    await tester.enterText(findField(), "widget");
    await tester.pump();
    await tester.pumpAndSettle();

    final replyHighlight = await replyHighlights(tester, "m1");
    // Twice in the first paragraph, once bold, once in the code block.
    expect(replyHighlight.highlightRects.length, 4);
    final bounds = tester.getRect(bubble("m1"));
    for (final rect in replyHighlight.highlightRects) {
      expect(bounds.contains(rect.topLeft), isTrue);
      expect(
        bounds.contains(rect.bottomRight - const Offset(0.1, 0.1)),
        isTrue,
      );
    }
    expect(replyHighlight.activeRect, isNotNull);

    // A bubble the query is not in draws no boxes and picks nothing out.
    final promptHighlight = await replyHighlights(tester, "m0");
    expect(promptHighlight.highlightRects, isEmpty);
    expect(promptHighlight.activeRect, isNull);

    // The next match moves the emphasis within the same bubble.
    final before = replyHighlight.activeRect;
    await tester.tap(
      find.widgetWithIcon(IconButton, Icons.keyboard_arrow_down),
    );
    await tester.pump();
    await tester.pumpAndSettle();
    expect(replyHighlight.highlightRects.length, 4);
    expect(replyHighlight.activeRect, isNot(before));
  });

  testWidgets("a query matching drawn markdown syntax finds nothing drawn", (
    tester,
  ) async {
    useWindow(tester, const Size(1400, 900));
    final id = await seed(tester);
    await openChat(tester, id);
    await openFind(tester);

    // The fence's language is a label on the block's bar, not code: the
    // model does not match it and the painter skips the bar.
    await tester.enterText(findField(), "dart");
    await tester.pump();
    await tester.pumpAndSettle();
    final replyHighlight = await replyHighlights(tester, "m1");
    expect(replyHighlight.highlightRects, isEmpty);
    expect(find.text("No matches"), findsOneWidget);

    // A ** is markup, never drawn.
    await tester.enterText(findField(), "**");
    await tester.pump();
    await tester.pumpAndSettle();
    expect(replyHighlight.highlightRects, isEmpty);
    expect(find.text("No matches"), findsOneWidget);
  });

  Future<String> seedOne(WidgetTester tester, MessagePart part) =>
      io(tester, () async {
        final chat = await app.repo.createChat(title: "at home");
        final full = chat.copyWith(
          messages: [
            Message(
              id: "m0",
              role: MessageRole.assistant,
              createdAt: DateTime(2026, 1, 1),
              parts: [part],
            ),
          ],
        );
        await app.writeChat(full, finished: true);
        return full.state.id;
      });

  testWidgets("an error is counted as it is drawn, prefix and all", (
    tester,
  ) async {
    useWindow(tester, const Size(1400, 900));
    final id = await seedOne(
      tester,
      const MessagePart.error(message: "the provider refused"),
    );
    await openChat(tester, id);
    await openFind(tester);
    await tester.enterText(findField(), "Error");
    await tester.pump();
    await tester.pumpAndSettle();

    expect(find.text("1/1"), findsOneWidget);
    final replyHighlight = await replyHighlights(tester, "m0");
    expect(replyHighlight.highlightRects, hasLength(1));
  });

  testWidgets("a query across a soft line break is counted and drawn", (
    tester,
  ) async {
    useWindow(tester, const Size(1400, 900));
    final id = await seedOne(
      tester,
      const MessagePart.text(text: "the widget\nis in lib"),
    );
    await openChat(tester, id);
    await openFind(tester);
    await tester.enterText(findField(), "widget is");
    await tester.pump();
    await tester.pumpAndSettle();

    expect(find.text("1/1"), findsOneWidget);
    final replyHighlight = await replyHighlights(tester, "m0");
    expect(replyHighlight.highlightRects, hasLength(1));
  });

  testWidgets("closing find takes the highlights away", (tester) async {
    useWindow(tester, const Size(1400, 900));
    final id = await seed(tester);
    await openChat(tester, id);
    await openFind(tester);
    await tester.enterText(findField(), "widget");
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.byType(FindHighlight), findsWidgets);

    await tester.tap(find.byTooltip("Close find"));
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.byType(FindHighlight), findsNothing);
  });
}
