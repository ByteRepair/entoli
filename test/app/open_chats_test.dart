import "dart:async";
import "dart:io";

import "package:agent_chat/app/chat_controller.dart";
import "package:agent_chat/app/open_chats.dart";
import "package:agent_chat/app/selection.dart";
import "package:flutter_test/flutter_test.dart";

import "../harness.dart";

void main() {
  late TestApp app;

  setUp(() => app = TestApp.create());
  tearDown(() => app.dispose());

  /// A chat opened in the pane, its controller built the way the page builds
  /// it.
  Future<String> open() async {
    final id = (await app.seedChat()).state.id;
    app.container.read(selectedChatIdProvider.notifier).select(id);
    app.container.read(chatControllerProvider(id));
    return id;
  }

  /// Selects enough other chats to push [id] out of the recent ones, then
  /// lets the container dispose what it let go.
  Future<void> openOthers() async {
    for (var i = 0; i < OpenChats.kept; i++) {
      await open();
    }
    await app.container.pump();
  }

  bool held(String id) => app.container.exists(chatControllerProvider(id));

  test("a chat selected more than five chats ago is let go, and its card "
      "states written", () async {
    final first = await open();
    await app.container
        .read(chatControllerProvider(first).notifier)
        .setCardState("call", {"page": 2});
    final second = await open();

    await openOthers();

    expect(held(first), isFalse);
    expect(held(second), isFalse);
    final written = File(app.config.cardStatesFile(first));
    await waitFor(written.existsSync, what: "sm.json");
    // Read from disk again, not from a copy kept in memory.
    written.deleteSync();
    await waitFor(
      () async => (await app.repo.cards.of(first)).of("call") == null,
      what: "the copy dropped",
    );
  });

  test("the five most recently selected stay", () async {
    final ids = [for (var i = 0; i < OpenChats.kept; i++) await open()];
    // Selected again: the most recent, not the oldest.
    app.container.read(selectedChatIdProvider.notifier).select(ids.first);
    await open();
    await app.container.pump();

    expect(held(ids.first), isTrue);
    expect(held(ids[1]), isFalse);
    expect(ids.skip(2).every(held), isTrue);
  });

  test("a chat with a turn running stays, and goes at the next selection "
      "after it ends", () async {
    final turn = Completer<void>();
    app.backend
      ..scriptedEvents = const []
      ..hold = turn;
    final id = await open();
    await app.container.read(chatControllerProvider(id).notifier).send("hi");

    await openOthers();
    expect(held(id), isTrue);

    turn.complete();
    await waitFor(
      () => !app.container.read(chatControllerProvider(id)).isRunning,
      what: "the turn",
    );
    await open();
    await app.container.pump();
    expect(held(id), isFalse);
  });

  test("a chat something listens to stays until the listener leaves", () async {
    final id = await open();
    final page = app.container.listen(chatControllerProvider(id), (_, _) {});

    await openOthers();
    expect(held(id), isTrue);

    page.close();
    await app.container.pump();
    expect(held(id), isFalse);
  });
}
