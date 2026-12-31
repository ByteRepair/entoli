import "package:entoli_app/providers.dart";
import "package:entoli_core/model/chat_repository.dart" show RemoteWriteFailed;
import "package:entoli_core/model/project.dart" show ProjectRef;
import "package:entoli_core/model/temp_chat_ttl.dart";
import "package:flutter/foundation.dart";
import "package:flutter_test/flutter_test.dart";

import "../harness.dart";

void main() {
  const ProjectRef work = (device: "device-1", project: "work");

  test("a refused change says why, snaps back, leaves this device's chats "
      "anchored where they were, and logs", () async {
    final saved = debugPrint;
    final logged = <String>[];
    debugPrint = (message, {wrapWidth}) => logged.add(message ?? "");
    addTearDown(() => debugPrint = saved);
    final hub = await testSyncHub();
    final app = TestApp.create(hub: hub);
    addTearDown(app.dispose);
    // The hub's settings exchange reads the store the app's own settings do,
    // as `main` binds it.
    hub.settingsSync.data = app.container.read(appDataProvider);
    final chat = await app.seedChat(project: "work");
    await app.makeTemporary(chat.state);
    Future<DateTime?> since() async => (await app.repo.listChats())
        .singleWhere((c) => c.id == chat.state.id)
        .tempTtlSince;
    final before = await since();
    expect(before, isNotNull);
    await Future<void>.delayed(const Duration(milliseconds: 5));

    final sub = app.container.listen(
      remoteProjectSettingsProvider(work),
      (_, _) {},
    );
    addTearDown(sub.close);
    final notifier = app.container.read(
      remoteProjectSettingsProvider(work).notifier,
    );
    // The row's own call, whose `guarded` wrapper shows the reason on screen.
    await expectLater(
      notifier.setTempChatTtl(TempChatTtl.days7),
      throwsA(
        isA<RemoteWriteFailed>().having(
          (e) => e.reason,
          "reason",
          contains("device-1 is not connected"),
        ),
      ),
    );

    // Back to what the device last said, and nothing re-anchored.
    expect(notifier.state.tempChatTtl, isNull);
    expect(await since(), before);
    expect(
      logged,
      contains(
        "[sync] work's settings would not change: device-1 is not connected",
      ),
    );
  });
}
