import "dart:convert";
import "dart:io";
import "dart:typed_data";

import "package:entoli_app/app/chat_session.dart";
import "package:entoli_app/app/new_chat_session.dart";
import "package:entoli_app/app/selection.dart";
import "package:entoli_app/ui/chat/chat_page.dart";
import "package:entoli_app/ui/chat/widgets/composer.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/server_prompts.dart";
import "package:entoli_core/store/chat_files.dart";
import "package:entoli_core/transcript/turn_driver.dart";
import "package:entoli_core/view/chat/widgets/message_bubble.dart";
import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";

import "../harness.dart";

class _RefusingDriver implements TurnDriver {
  @override
  Future<void> send(
    String text, {
    List<Attachment> attachments = const [],
    bool queue = false,
  }) async => throw const UnsentPrompt("that prompt is not offered");

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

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

  Future<Map<String, dynamic>?> readAppState(WidgetTester tester) =>
      io(tester, () async {
        final file = File(app.config.appStateFile);
        if (!file.existsSync()) return null;
        return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      });

  Future<Map<String, dynamic>> readChatState(
    WidgetTester tester,
    String chatId,
  ) => io(
    tester,
    () async =>
        jsonDecode(File(app.config.stateFile(chatId)).readAsStringSync())
            as Map<String, dynamic>,
  );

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

    final saved = await readChatState(tester, first);
    expect(saved["draft"], "half written");

    selection.select(first);
    await settleIo(tester);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      "half written",
    );
  });

  testWidgets("typed blockquote text comes back as typed", (tester) async {
    final (first, second) = await io(tester, () async {
      final a = await app.repo.createChat(title: "first");
      final b = await app.repo.createChat(title: "second");
      return (a.state.id, b.state.id);
    });
    final selection = app.container.read(selectedChatIdProvider.notifier);
    await open(tester, first);

    await tester.enterText(find.byType(TextField), ">foo");
    await tester.pump();
    selection.select(second);
    await settleIo(tester);
    selection.select(first);
    await settleIo(tester);

    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      ">foo",
    );
  });

  testWidgets("a draft's files are saved under the chat's draft directory", (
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

    await io(tester, () async {
      expect(Directory(app.config.resourcesDir(first)).listSync(), isEmpty);
      expect(Directory(app.config.draftDir(first)).listSync(), hasLength(1));
    });

    selection.select(first);
    await settleIo(tester);
    final restored = app.container.read(chatSessionProvider(first));
    expect(restored.text.text, "see this");
    expect(restored.composer.attachments.single.filename, "note.txt");
    expect(restored.composer.attachments.single.bytes, [1, 2, 3]);
  });

  testWidgets("sending clears the saved draft and its files", (tester) async {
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
    session.text.edit("sent at last", "sent at last".length);
    await tester.pump();
    selection.select(second);
    await settleIo(tester);
    selection.select(first);
    await settleIo(tester);

    await tester.tap(find.byTooltip("Send"));
    await pumpUntil(tester, find.byType(MessageBubble));
    await settleIo(tester);

    final saved = await readChatState(tester, first);
    expect(saved["draft"], isNull);
    expect(saved["draftFiles"], isEmpty);
    await io(tester, () async {
      expect(Directory(app.config.draftDir(first)).listSync(), isEmpty);
    });
  });

  testWidgets("a failed send puts the draft back and keeps it", (tester) async {
    final first = (await io(
      tester,
      () => app.repo.createChat(title: "first"),
    )).state.id;
    final second = (await io(
      tester,
      () => app.repo.createChat(title: "second"),
    )).state.id;
    final selection = app.container.read(selectedChatIdProvider.notifier);
    await open(tester, first);

    final session = app.container.read(chatSessionProvider(first));
    final note = Attachment(
      filename: "note.txt",
      mimeType: "text/plain",
      bytes: Uint8List.fromList([1, 2, 3]),
    );
    session.composer.attach([note]);
    session.text.edit("did not go", "did not go".length);
    await tester.pump();
    selection.select(second);
    await settleIo(tester);
    selection.select(first);
    await settleIo(tester);

    final restored = app.container.read(chatSessionProvider(first));
    final said = restored.text.message;
    final files = restored.composer.attachments;
    restored.text.clear();
    restored.composer.unattach(0);
    await settleIo(tester);

    final told = <String>[];
    await restored.send(_RefusingDriver(), said, files, say: told.add);
    await settleIo(tester);

    expect(told, hasLength(1));
    expect(restored.text.text, "did not go");
    expect(restored.composer.attachments.single.filename, "note.txt");
    final saved = await readChatState(tester, first);
    expect(saved["draft"], "did not go");
    await io(tester, () async {
      expect(Directory(app.config.draftDir(first)).listSync(), hasLength(1));
    });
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

    final saved = await readAppState(tester);
    expect(saved?["draft"], "a new idea");

    selection.select(null);
    await settleIo(tester);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      "a new idea",
    );
  });

  testWidgets("a new-chat prompt link replaces the restored draft", (
    tester,
  ) async {
    await app.pump(tester, const ChatPage(), settle: false);
    await pumpUntil(tester, find.byType(Composer));
    await settleIo(tester);

    final first = app.container.read(newChatSessionProvider);
    first.composer.attach([
      Attachment(
        filename: "note.txt",
        mimeType: "text/plain",
        bytes: Uint8List.fromList([1, 2, 3]),
      ),
    ]);
    first.text.edit("old idea", "old idea".length);
    await tester.pump();
    final chat = await io(tester, () => app.seedChat());
    final selection = app.container.read(selectedChatIdProvider.notifier);
    selection.select(chat.state.id);
    await settleIo(tester);

    selection.select(null);
    await settleIo(tester);
    final restored = app.container.read(newChatSessionProvider);
    expect(restored.composer.attachments, hasLength(1));

    app.container.read(newChatPromptProvider.notifier).set("from a link");
    await tester.pump();
    expect(restored.composer.attachments, isEmpty);

    await tester.enterText(find.byType(TextField), "");
    await tester.pump();
    selection.select(chat.state.id);
    await settleIo(tester);

    final saved = await readAppState(tester);
    expect(saved?["draft"], isNull);
    await io(tester, () async {
      expect(Directory(app.config.appStateResourcesDir).listSync(), isEmpty);
    });
  });

  testWidgets("other keys in the data directory's state.json are kept", (
    tester,
  ) async {
    await io(tester, () async {
      File(app.config.appStateFile).writeAsStringSync(jsonEncode({"other": 1}));
    });
    await app.pump(tester, const ChatPage(), settle: false);
    await pumpUntil(tester, find.byType(Composer));
    await settleIo(tester);

    await tester.enterText(find.byType(TextField), "a new idea");
    await tester.pump();
    final chat = await io(tester, () => app.seedChat());
    final selection = app.container.read(selectedChatIdProvider.notifier);
    selection.select(chat.state.id);
    await settleIo(tester);
    expect((await readAppState(tester))?["other"], 1);

    selection.select(null);
    await settleIo(tester);
    await tester.enterText(find.byType(TextField), "");
    await tester.pump();
    selection.select(chat.state.id);
    await settleIo(tester);

    final saved = await readAppState(tester);
    expect(saved?["other"], 1);
    expect(saved?["draft"], isNull);
  });

  test("a chat draft file is not synced", () {
    expect(ChatFiles.isNameable("chat/draft/note.txt"), isFalse);
    expect(ChatFiles.isNameable("chat/resources/note.txt"), isTrue);
  });
}
