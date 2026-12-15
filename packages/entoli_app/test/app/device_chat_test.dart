import "package:entoli_app/app/devices/chat.dart";
import "package:entoli_app/data/sync/sync_hub.dart" show RemoteChatEntry;
import "package:flutter_test/flutter_test.dart";

import "../harness.dart";

void main() {
  late TestApp app;
  tearDown(() => app.dispose());

  RemoteChatEntry onDesk(String id) => RemoteChatEntry(
    chatId: id,
    deviceId: "desk",
    deviceName: "Desktop",
    state: makeState(id),
    online: true,
  );

  group("what this device holds of a chat", () {
    test("is a chat of this device's own", () async {
      app = TestApp.create();
      final chat = await app.repo.createChat();

      expect(
        app.container.read(localChatProvider(chat.state.id)).livesHere,
        isTrue,
      );
    });

    test("answers for one a paired device runs, and builds nothing", () {
      app = TestApp.create(remotes: [onDesk("theirs")]);
      final held = app.container.read(localChatProvider("theirs"));

      expect(held.isOpen, isFalse);
      expect(held.isRunning, isFalse);
      expect(held.openHome, isNull);
      held.reload();
      expect(held.isOpen, isFalse);
    });
  });
}
