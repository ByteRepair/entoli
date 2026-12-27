import "package:entoli_app/app/chat/chat_providers.dart";
import "package:entoli_app/app/devices/chat.dart";
import "package:entoli_app/app/devices/device.dart" show Access;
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
    test("is not open until something reads it", () async {
      app = TestApp.create();
      final chat = await app.repo.createChat();
      final held = app.container.read(heldChatProvider(chat.state.id));

      expect(held.isOpen, isFalse);
      app.container.read(held.view);
      expect(held.isOpen, isTrue);
    });

    test("reading where a local chat lives does not build its room", () async {
      app = TestApp.create();
      final chat = await app.repo.createChat();
      final on = app.container.read(deviceChatProvider(chat.state.id));

      expect(app.container.read(on.homeName), isNull);
      expect(app.container.read(on.access), Access.full);
      expect(app.container.read(on.kept), isFalse);
      expect(
        app.container.exists(localChatHostProvider(chat.state.id)),
        isFalse,
      );
    });

    test("answers for one a paired device runs, and builds nothing", () {
      app = TestApp.create(remotes: [onDesk("theirs")]);
      final held = app.container.read(heldChatProvider("theirs"));

      expect(held.isOpen, isFalse);
      expect(held.isRunning, isFalse);
      expect(held.openHosted, isNull);
      held.reload();
      expect(held.isOpen, isFalse);
    });
  });
}
