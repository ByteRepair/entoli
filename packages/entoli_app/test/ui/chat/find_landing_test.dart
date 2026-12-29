import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:super_sliver_list/super_sliver_list.dart";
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

  /// [count] paragraphs, with the needle in the ones whose index is in
  /// [needles].
  String lines(int count, Set<int> needles) => [
    for (var i = 0; i < count; i++)
      needles.contains(i) ? "paragraph $i needle here" : "paragraph $i filler",
  ].join("\n\n");

  Future<String> seed(WidgetTester tester, List<Message> messages) =>
      io(tester, () async {
        final chat = await app.repo.createChat(title: "at home");
        final full = chat.copyWith(messages: messages);
        await app.writeChat(full, finished: true);
        return full.state.id;
      });

  Message said(String id, MessageRole role, String text) => Message(
    id: id,
    role: role,
    createdAt: DateTime(2026, 1, 1),
    parts: [MessagePart.text(text: text)],
  );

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

  Future<void> openFindAndType(WidgetTester tester, String query) async {
    await tester.tap(find.byTooltip("Find in conversation"));
    await tester.pump();
    await tester.pump();
    await settleIo(tester);
    await tester.enterText(findField(), query);
    await tester.pump();
    await tester.pumpAndSettle();
  }

  Rect viewport(WidgetTester tester) =>
      tester.getRect(find.byType(SuperListView));

  /// The scroll offset after each frame until the view stops moving, for
  /// telling one move from two.
  Future<List<double>> offsetsWhileMoving(WidgetTester tester) async {
    final position = tester
        .state<ScrollableState>(
          find.descendant(
            of: find.byType(SuperListView),
            matching: find.byType(Scrollable),
          ),
        )
        .position;
    final offsets = <double>[];
    var still = 0;
    for (var i = 0; i < 120 && still < 10; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      final at = position.pixels;
      still = offsets.isNotEmpty && offsets.last == at ? still + 1 : 0;
      offsets.add(at);
    }
    expect(still, 10, reason: "the move never came to rest");
    return offsets;
  }

  /// Asserts the view went one way and only that way, without coming to rest
  /// on the way.
  void expectOneMoveUp(List<double> offsets) {
    expect(offsets.last, lessThan(offsets.first));
    // The frames between setting off and coming to rest: the ones ahead of
    // the first that moved are the wait for the frame to lay out, the ones
    // after the first that arrived are the view sitting still.
    final moved = offsets.sublist(
      offsets.indexWhere((at) => at != offsets.first),
      offsets.indexOf(offsets.last) + 1,
    );
    expect(moved.length, greaterThan(1));
    for (var i = 1; i < moved.length; i++) {
      // Up the conversation only, and never a frame still: the view did not
      // go for the top of the reply and come back down to the words, nor
      // stop at the reply's top before setting off again.
      expect(moved[i], lessThan(moved[i - 1] + 0.5));
      expect(moved[i], isNot(moved[i - 1]));
    }
  }

  testWidgets("a match deep in a tall reply lands on screen", (tester) async {
    useWindow(tester, const Size(1400, 900));
    final id = await seed(tester, [
      said("m0", MessageRole.user, "go"),
      said("m1", MessageRole.assistant, lines(120, {105})),
    ]);
    await openChat(tester, id);
    await openFindAndType(tester, "needle");

    final render = tester.renderObject<RenderFindHighlight>(
      find.descendant(of: bubble("m1"), matching: find.byType(FindHighlight)),
    );
    final rect = render.activeRect;
    expect(rect, isNotNull);
    final window = viewport(tester);
    expect(rect!.top, greaterThanOrEqualTo(window.top));
    expect(rect.bottom, lessThanOrEqualTo(window.bottom));
    expect(find.text("1/1"), findsOneWidget);
  });

  testWidgets("a match above the view is gone to in one move", (tester) async {
    useWindow(tester, const Size(1400, 900));
    final id = await seed(tester, [
      said("m0", MessageRole.user, "go"),
      said("m1", MessageRole.assistant, lines(200, {150})),
    ]);
    await openChat(tester, id);
    await openFind(tester);
    await tester.enterText(findField(), "needle");
    await tester.pump();

    final window = viewport(tester);
    final render = tester.renderObject<RenderFindHighlight>(
      find.descendant(of: bubble("m1"), matching: find.byType(FindHighlight)),
    );
    // The chat opens at its newest, so the words are above the view.
    expect(render.activeRect!.top, lessThan(window.top));

    expectOneMoveUp(await offsetsWhileMoving(tester));
    final rect = render.activeRect!;
    expect(rect.top, inInclusiveRange(window.top, window.bottom));
    expect(rect.bottom, lessThanOrEqualTo(window.bottom));
  });

  testWidgets("stepping within one reply scrolls the occurrence, not the row", (
    tester,
  ) async {
    useWindow(tester, const Size(1400, 900));
    final id = await seed(tester, [
      said("m0", MessageRole.user, "go"),
      said("m1", MessageRole.assistant, lines(200, {20, 170})),
    ]);
    await openChat(tester, id);
    await openFindAndType(tester, "needle");

    final render = tester.renderObject<RenderFindHighlight>(
      find.descendant(of: bubble("m1"), matching: find.byType(FindHighlight)),
    );
    final window = viewport(tester);
    final first = render.activeRect!;
    expect(first.top, inInclusiveRange(window.top, window.bottom));
    final topBefore = tester.getRect(bubble("m1")).top;
    final firstInRow = first.top - topBefore;

    await tester.tap(
      find.widgetWithIcon(IconButton, Icons.keyboard_arrow_down),
    );
    await tester.pump();
    await tester.pumpAndSettle();

    final second = render.activeRect!;
    expect(find.text("2/2"), findsOneWidget);
    // Both occurrences are scrolled to the same place on screen, so what
    // moved is the row and the occurrence's place inside it.
    expect(second.top, inInclusiveRange(window.top, window.bottom));
    expect(second.bottom, lessThanOrEqualTo(window.bottom));
    final rowAfter = tester.getRect(bubble("m1")).top;
    expect(rowAfter, lessThan(topBefore));
    expect(second.top - rowAfter, greaterThan(firstInRow));

    // Stepping back up to the first occurrence brings it into view again.
    await tester.tap(find.widgetWithIcon(IconButton, Icons.keyboard_arrow_up));
    await tester.pump();
    await tester.pumpAndSettle();
    final back = render.activeRect!;
    expect(find.text("1/2"), findsOneWidget);
    expect(back.top, inInclusiveRange(window.top, window.bottom));
    expect(back.bottom, lessThanOrEqualTo(window.bottom));
  });

  testWidgets("stepping within a message scrolled away brings it back", (
    tester,
  ) async {
    useWindow(tester, const Size(1400, 900));
    final id = await seed(tester, [
      said("m0", MessageRole.user, "go"),
      said("m1", MessageRole.assistant, lines(200, {20, 170})),
      for (var i = 0; i < 20; i++) said("f$i", MessageRole.user, "filler $i"),
    ]);
    await openChat(tester, id);
    await openFindAndType(tester, "needle");
    // Both matches are in the one tall reply, so the first is picked and the
    // view is put on it.
    expect(find.text("1/2"), findsOneWidget);
    expect(bubble("m1"), findsOneWidget);

    // Back to the newest messages, far enough that the reply's row is gone.
    await tester.tap(find.byTooltip("Jump to latest"));
    await tester.pump();
    await tester.pumpAndSettle();
    expect(bubble("m1"), findsNothing);

    // Stepping to the next occurrence is in the same message, whose row has
    // to come back before the occurrence can.
    await tester.tap(
      find.widgetWithIcon(IconButton, Icons.keyboard_arrow_down),
    );
    await tester.pump();
    // One move, up: the row and the occurrence in it arrive together, with
    // no stop at the top of the reply on the way.
    expectOneMoveUp(await offsetsWhileMoving(tester));
    expect(find.text("2/2"), findsOneWidget);
    final window = viewport(tester);
    final render = tester.renderObject<RenderFindHighlight>(
      find.descendant(of: bubble("m1"), matching: find.byType(FindHighlight)),
    );
    final rect = render.activeRect!;
    expect(rect.top, inInclusiveRange(window.top, window.bottom));
    expect(rect.bottom, lessThanOrEqualTo(window.bottom));
  });

  testWidgets("a match found while the chat is still settling is reached", (
    tester,
  ) async {
    useWindow(tester, const Size(1400, 900));
    final id = await seed(tester, [
      said("m0", MessageRole.user, "the needle is here"),
      for (var i = 1; i < 200; i++) said("m$i", MessageRole.user, "filler $i"),
    ]);
    // Opened and searched at once, before the settle that lands a chat at its
    // end has finished measuring the rows: it must not keep pulling the view
    // back to the end over the move to the match.
    app.container.read(selectedChatIdProvider.notifier).select(id);
    await app.pump(tester, const ChatPage(), settle: false);
    await pumpUntil(tester, find.byTooltip("Find in conversation"));
    await tester.tap(find.byTooltip("Find in conversation"));
    await tester.pump();
    await tester.pump();
    await tester.enterText(findField(), "needle");
    await tester.pump();

    expectOneMoveUp(await offsetsWhileMoving(tester));
    expect(find.text("1/1"), findsOneWidget);
    final window = viewport(tester);
    final render = tester.renderObject<RenderFindHighlight>(
      find.descendant(of: bubble("m0"), matching: find.byType(FindHighlight)),
    );
    final rect = render.activeRect!;
    expect(rect.top, inInclusiveRange(window.top, window.bottom));
    expect(rect.bottom, lessThanOrEqualTo(window.bottom));
  });

  testWidgets("stepping to another message brings its row into view", (
    tester,
  ) async {
    useWindow(tester, const Size(1400, 900));
    final id = await seed(tester, [
      for (var i = 0; i < 30; i++)
        said(
          "m$i",
          i.isEven ? MessageRole.user : MessageRole.assistant,
          i == 5 || i == 25 ? "the needle is here" : "filler $i",
        ),
    ]);
    await openChat(tester, id);
    await openFindAndType(tester, "needle");

    final window = viewport(tester);
    // The chat opens at its newest message, so the first match picked is the
    // later one: the one at or after the top of the view.
    expect(find.text("2/2"), findsOneWidget);
    final last = tester.getRect(bubble("m25"));
    expect(last.top, inInclusiveRange(window.top, window.bottom));

    // Stepping on wraps to the earlier match and brings its row into view.
    await tester.tap(
      find.widgetWithIcon(IconButton, Icons.keyboard_arrow_down),
    );
    await tester.pump();
    await tester.pumpAndSettle();

    expect(find.text("1/2"), findsOneWidget);
    final first = tester.getRect(bubble("m5"));
    expect(first.top, inInclusiveRange(window.top, window.bottom));
  });
}
