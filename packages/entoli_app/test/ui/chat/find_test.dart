import "package:flutter_test/flutter_test.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_app/app/chat_session.dart";
import "package:entoli_app/ui/chat/chat_page.dart";
import "package:entoli_app/ui/chat/widgets/composer.dart";
import "package:entoli_app/ui/selection.dart";

import "../../harness.dart";

void main() {
  late TestApp app;

  setUp(() => app = TestApp.create());
  tearDown(() => app.dispose());

  Future<void> openChat(WidgetTester tester, String chatId) async {
    app.container.read(selectedChatIdProvider.notifier).select(chatId);
    await app.pump(tester, const ChatPage(), settle: false);
    await pumpUntil(tester, find.byType(Composer));
    await settleIo(tester);
  }

  testWidgets("the titlebar button puts find up and takes it down", (
    tester,
  ) async {
    final chat = await io(tester, () async {
      final chat = await app.repo.createChat(title: "at home");
      final full = chat.copyWith(
        messages: [
          Message(
            id: "m1",
            role: MessageRole.user,
            createdAt: DateTime(2026),
            parts: const [MessagePart.text(text: "hello")],
          ),
        ],
      );
      await app.writeChat(full, finished: true);
      return full;
    });
    await openChat(tester, chat.state.id);

    final state = app.container.read(chatSessionProvider(chat.state.id)).find;
    final button = find.byTooltip("Find in conversation");
    expect(button, findsOneWidget);
    expect(state.open, isFalse);

    await tester.tap(button);
    await tester.pump();
    expect(state.open, isTrue);

    await tester.tap(button);
    await tester.pump();
    expect(state.open, isFalse);
  });

  testWidgets("a chat with nothing said still has the button, as the command", (
    tester,
  ) async {
    // The command is available on any chat shown, so the bar's button is too.
    final chat = await io(tester, () => app.repo.createChat(title: "empty"));
    await openChat(tester, chat.state.id);
    expect(find.byTooltip("Find in conversation"), findsOneWidget);
  });
}
