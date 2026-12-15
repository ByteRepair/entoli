import "package:entoli_app/app/devices/chat.dart";
import "package:entoli_app/data/sync/sync_hub.dart" show RemoteChatEntry;
import "package:flutter_riverpod/misc.dart" show ProviderException;
import "package:flutter_test/flutter_test.dart";

import "../harness.dart";

void main() {
  late TestApp app;
  tearDown(() => app.dispose());

  RemoteChatEntry onDesk(String id, {bool copied = false}) => RemoteChatEntry(
    chatId: id,
    deviceId: "desk",
    deviceName: "Desktop",
    state: makeState(id),
    online: true,
    local: copied,
  );

  group("the chat as this device runs it", () {
    test("is a chat of this device's own", () async {
      app = TestApp.create();
      final chat = await app.repo.createChat();

      expect(
        app.container.read(localChatProvider(chat.state.id)).livesHere,
        isTrue,
      );
    });

    test("is a copy kept of a paired device's", () {
      app = TestApp.create(remotes: [onDesk("kept", copied: true)]);

      expect(app.container.read(localChatProvider("kept")), isA<CopiedChat>());
    });

    test("is refused for one that runs on a paired device", () {
      app = TestApp.create(remotes: [onDesk("theirs")]);

      expect(
        () => app.container.read(localChatProvider("theirs")),
        throwsA(
          isA<ProviderException>().having(
            (e) => e.exception,
            "exception",
            isA<StateError>(),
          ),
        ),
      );
    });
  });
}
