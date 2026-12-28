import "dart:ui" show PointerDeviceKind;

import "package:flutter/material.dart";
import "package:flutter/services.dart";
import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_app/app/chat_session.dart";
import "package:entoli_app/ui/chat/chat_page.dart";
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

  Finder composerField() => find.descendant(
    of: find.byType(Composer),
    matching: find.byType(TextField),
  );

  Finder findField() => find.descendant(
    of: find.byType(FindBar),
    matching: find.byType(TextField),
  );

  Future<void> openFind(WidgetTester tester) async {
    await tester.tap(find.byTooltip("Find in conversation"));
    await tester.pump();
    await tester.pump();
    await settleIo(tester);
  }

  IconButton button(WidgetTester tester, IconData icon) =>
      tester.widget<IconButton>(find.widgetWithIcon(IconButton, icon));

  EditableText editable(WidgetTester tester) => tester.widget<EditableText>(
    find.descendant(of: findField(), matching: find.byType(EditableText)),
  );

  testWidgets("find takes the composer's place and gives its draft back", (
    tester,
  ) async {
    final id = await seed(tester, ["hello there"]);
    await openChat(tester, id);
    await tester.enterText(composerField(), "half a message");
    await tester.pump();

    await openFind(tester);
    expect(find.byType(FindBar), findsOneWidget);
    expect(find.byType(Composer), findsNothing);

    await tester.tap(find.byTooltip("Close find"));
    await tester.pump();
    expect(find.byType(FindBar), findsNothing);
    expect(find.byType(Composer), findsOneWidget);
    expect(
      tester.widget<TextField>(composerField()).controller!.text,
      "half a message",
    );
  });

  testWidgets("the counter reads nothing, no matches, or which of how many", (
    tester,
  ) async {
    final id = await seed(tester, ["a widget", "b widget", "c widget"]);
    await openChat(tester, id);
    await openFind(tester);

    expect(find.text("No matches"), findsNothing);
    expect(find.text("1/1"), findsNothing);
    expect(button(tester, Icons.keyboard_arrow_down).onPressed, isNull);
    expect(button(tester, Icons.keyboard_arrow_up).onPressed, isNull);

    await tester.enterText(findField(), "zzz");
    await tester.pump();
    expect(find.text("No matches"), findsOneWidget);
    expect(button(tester, Icons.keyboard_arrow_down).onPressed, isNull);

    await tester.enterText(findField(), "widget");
    await tester.pump();
    expect(find.text("1/3"), findsOneWidget);
    expect(button(tester, Icons.keyboard_arrow_down).onPressed, isNotNull);

    await tester.tap(
      find.widgetWithIcon(IconButton, Icons.keyboard_arrow_down),
    );
    await tester.pump();
    expect(find.text("2/3"), findsOneWidget);
    await tester.tap(
      find.widgetWithIcon(IconButton, Icons.keyboard_arrow_down),
    );
    await tester.pump();
    expect(find.text("3/3"), findsOneWidget);
    await tester.tap(
      find.widgetWithIcon(IconButton, Icons.keyboard_arrow_down),
    );
    await tester.pump();
    expect(find.text("1/3"), findsOneWidget);
    await tester.tap(find.widgetWithIcon(IconButton, Icons.keyboard_arrow_up));
    await tester.pump();
    expect(find.text("3/3"), findsOneWidget);
  });

  testWidgets("enter steps and shift+enter steps back, never a newline", (
    tester,
  ) async {
    final id = await seed(tester, ["a widget", "b widget", "c widget"]);
    await openChat(tester, id);
    await openFind(tester);
    await tester.enterText(findField(), "widget");
    await tester.pump();
    expect(find.text("1/3"), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(find.text("2/3"), findsOneWidget);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pump();
    expect(find.text("1/3"), findsOneWidget);
    expect(tester.widget<TextField>(findField()).controller!.text, "widget");
  });

  testWidgets("escape closes find and brings the composer back", (
    tester,
  ) async {
    final id = await seed(tester, ["hello there"]);
    await openChat(tester, id);
    await openFind(tester);
    expect(find.byType(FindBar), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(find.byType(FindBar), findsNothing);
    expect(find.byType(Composer), findsOneWidget);
  });

  testWidgets("a second find command takes the field and picks it clean", (
    tester,
  ) async {
    final id = await seed(tester, ["a widget"]);
    await openChat(tester, id);
    final session = app.container.read(chatSessionProvider(id));
    session.find.setQuery("widget");
    await openFind(tester);
    // The field gives the focus up — a click into the conversation does —
    // and the very first command after that takes it back.
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    expect(editable(tester).focusNode.hasFocus, isFalse);

    session.find.openFind();
    await tester.pump();
    expect(editable(tester).focusNode.hasFocus, isTrue);
    expect(
      editable(tester).controller.selection,
      const TextSelection(baseOffset: 0, extentOffset: 6),
    );
  });

  testWidgets("a press on a step button leaves the field focused", (
    tester,
  ) async {
    final id = await seed(tester, ["a widget", "b widget"]);
    await openChat(tester, id);
    await openFind(tester);
    await tester.enterText(findField(), "widget");
    await tester.pump();
    expect(editable(tester).focusNode.hasFocus, isTrue);

    // A desktop mouse press: anywhere outside the field's own tap region
    // would drop its focus, taking Enter and Escape with it.
    await tester.tap(
      find.widgetWithIcon(IconButton, Icons.keyboard_arrow_down),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    expect(editable(tester).focusNode.hasFocus, isTrue);
    expect(find.text("2/2"), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(find.byType(FindBar), findsNothing);
  });

  testWidgets("a phone's width at double text size fits the bar", (
    tester,
  ) async {
    useWindow(tester, const Size(320, 640));
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final id = await seed(tester, ["a widget", "b widget", "c widget"]);
    await openChat(tester, id);
    await openFind(tester);
    await tester.enterText(findField(), "widget");
    await tester.pump();

    expect(tester.takeException(), isNull);
    // Which of the three it lands on depends on what the view's top was.
    expect(find.textContaining("/3"), findsOneWidget);
    expect(tester.getSize(findField()).width, greaterThan(0));
    expect(tester.getRect(find.byType(FindBar)).right, lessThanOrEqualTo(320));
  });
}
