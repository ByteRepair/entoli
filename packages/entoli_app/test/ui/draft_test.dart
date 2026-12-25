import "dart:convert";
import "dart:io";
import "dart:typed_data";

import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:entoli_app/app/chat_session.dart";
import "package:entoli_app/app/selection.dart";
import "package:entoli_app/ui/chat/chat_page.dart";
import "package:entoli_app/ui/chat/widgets/composer.dart";
import "package:entoli_core/model/models.dart";

import "../harness.dart";

void main() {
  late TestApp app;

  setUp(() => app = TestApp.create());
  tearDown(() => app.dispose());

  Future<void> open(WidgetTester tester, String chatId) async {
    app.container.read(selectedChatIdProvider.notifier).select(chatId);
    await app.pump(tester, const ChatPage(), settle: false);
    await pumpUntil(tester, find.byType(Composer));
    await settleIo(tester);
  }

  testWidgets("a chat's draft is saved to its state.json and comes back", (
    tester,
  ) async {
    final (first, second) = await io(tester, () async {
      final a = await app.repo.createChat(title: "first");
      final b = await app.repo.createChat(title: "second");
      return (a.state.id, b.state.id);
    });
    final selection = app.container.read(selectedChatIdProvider.notifier);
    await open(tester, first);

    await tester.enterText(find.byType(TextField), "half written");
    await tester.pump();
    selection.select(second);
    await settleIo(tester);

    final saved = await io(
      tester,
      () async =>
          jsonDecode(File(app.config.stateFile(first)).readAsStringSync())
              as Map<String, dynamic>,
    );
    expect(saved["draft"], "half written");

    selection.select(first);
    await settleIo(tester);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      "half written",
    );
  });

  testWidgets("a draft's files are saved under the chat's resources", (
    tester,
  ) async {
    final (first, second) = await io(tester, () async {
      final a = await app.repo.createChat(title: "first");
      final b = await app.repo.createChat(title: "second");
      return (a.state.id, b.state.id);
    });
    final selection = app.container.read(selectedChatIdProvider.notifier);
    await open(tester, first);

    final session = app.container.read(chatSessionProvider(first));
    session.composer.attach([
      Attachment(
        filename: "note.txt",
        mimeType: "text/plain",
        bytes: Uint8List.fromList([1, 2, 3]),
      ),
    ]);
    session.text.edit("see this", "see this".length);
    await tester.pump();
    selection.select(second);
    await settleIo(tester);

    selection.select(first);
    await settleIo(tester);
    final restored = app.container.read(chatSessionProvider(first));
    expect(restored.text.text, "see this");
    expect(restored.composer.attachments.single.filename, "note.txt");
    expect(restored.composer.attachments.single.bytes, [1, 2, 3]);
  });

  testWidgets("the new-chat draft is kept in the data directory's state.json", (
    tester,
  ) async {
    await app.pump(tester, const ChatPage(), settle: false);
    await pumpUntil(tester, find.byType(Composer));
    await settleIo(tester);

    await tester.enterText(find.byType(TextField), "a new idea");
    await tester.pump();
    final chat = await io(tester, () => app.seedChat());
    final selection = app.container.read(selectedChatIdProvider.notifier);
    selection.select(chat.state.id);
    await settleIo(tester);

    final saved = await io(
      tester,
      () async =>
          jsonDecode(File(app.config.appStateFile).readAsStringSync())
              as Map<String, dynamic>,
    );
    expect(saved["draft"], "a new idea");

    selection.select(null);
    await settleIo(tester);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      "a new idea",
    );
  });
}
