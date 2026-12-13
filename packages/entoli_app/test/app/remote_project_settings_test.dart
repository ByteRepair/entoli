import "package:entoli_app/data/sync/sync_hub.dart" show RemoteProject;
import "package:entoli_app/providers.dart";
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/temp_chat_ttl.dart";
import "package:entoli_core/model/project.dart" show ProjectRef;
import "package:entoli_core/model/project_settings.dart";
import "package:flutter_test/flutter_test.dart";

import "../harness.dart";

void main() {
  const ProjectRef work = (device: "device-1", project: "work");

  test("replacing a paired device's project leaves this device's chats "
      "anchored where they were", () async {
    final app = TestApp.create(
      hub: await testSyncHub(),
      remoteProjects: {work: RemoteProject(ProjectSettings(), AppSettings())},
    );
    addTearDown(app.dispose);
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
    await app.container
        .read(remoteProjectSettingsProvider(work).notifier)
        .replace(ProjectSettings(tempChatTtl: TempChatTtl.days7));

    expect(await since(), before);
  });
}
