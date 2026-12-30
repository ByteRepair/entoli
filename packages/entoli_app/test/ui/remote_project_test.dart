import "package:file/local.dart";
import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";
import "package:entoli_app/data/sync/peers.dart" show PeerState, PeerStatus;
import "package:entoli_app/data/sync/sync_hub.dart"
    show RemoteChatEntry, RemoteProject;
import "package:entoli_core/model/confinement.dart";
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/project.dart" show ProjectRef, localProject;
import "package:entoli_core/model/prompt_library.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/settings/address.dart";
import "package:entoli_core/model/settings/origin.dart";
import "package:entoli_core/model/shell.dart" show UnavailableShell;
import "package:entoli_shell/host_project_folders.dart";
import "package:entoli_app/app/sidebar/sidebar_project.dart" show pinnedHeading;
import "package:entoli_app/app/project_groups.dart";
import "package:entoli_app/app/remote_projects.dart";
import "package:entoli_app/ui/widgets/search_field.dart" show ListHeading;
import "package:entoli_app/ui/sidebar/project_settings_page.dart";
import "package:entoli_app/ui/widgets/resettable_field.dart";
import "package:entoli_app/ui/sidebar/sidebar.dart";
import "package:entoli_app/providers.dart"
    show appDataProvider, remoteChatsProvider, syncPeersProvider;
import "package:entoli_app/ui/selection.dart";

import "../data/builtin/builtin_fakes.dart" show FakeShell, ok;
import "../fakes.dart";
import "../harness.dart";

/// A project on a paired device: the page reads what that device answered.
void main() {
  const ProjectRef work = (device: "device-1", project: "work");

  RemoteChatEntry entry({required bool online, required bool kept}) =>
      RemoteChatEntry(
        chatId: "remote-1",
        deviceId: "device-1",
        deviceName: "Desktop",
        state: ChatState(
          id: "remote-1",
          title: "On the desktop",
          project: "work",
          createdAt: DateTime.utc(2026, 1, 1),
          updatedAt: DateTime.utc(2026, 1, 2),
        ),
        online: online,
        kept: kept,
      );

  TestApp appWith({
    required bool online,
    bool answered = true,
    bool kept = false,
    bool? sandboxed,
    Confinement hostConfinement = Confinement.none,
  }) => TestApp.create(
    hostConfinement: hostConfinement,
    remotes: [entry(online: online, kept: kept)],
    remoteProjects: {
      if (answered)
        work: RemoteProject(
          library: PromptLibrary([
            PromptDocument(
              kind: CompletionKind.skill,
              name: "deploy",
              frontmatter: const {},
              body: "",
            ),
          ]),
          sandboxed: sandboxed,
        ),
    },
  );

  late TestApp app;
  tearDown(() => app.dispose());

  /// A page still waiting draws a spinner, which never settles.
  Future<void> open(
    WidgetTester tester,
    String project, {
    bool settle = true,
  }) async {
    useWindow(tester, const Size(1000, 4000));
    // The device's project settings document, as its replica holds them here.
    await io(
      tester,
      () => app.container
          .read(appDataProvider)
          .update(
            SettingAddress.project(
              SettingsOrigin.device("device-1"),
              project: "work",
            ),
            change: (doc) => doc.setAll({
              SettingKeys.description: "Asked on the desktop",
              SettingKeys.omada: true,
            }),
          ),
    );
    await app.pump(
      tester,
      ProjectSettingsPage(project: project, device: "device-1"),
      settle: settle,
    );
  }

  testWidgets("it waits for the device to answer", (tester) async {
    app = appWith(online: true, answered: false);
    await open(tester, "work", settle: false);
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text("Project name"), findsNothing);
  });

  testWidgets("a project the device no longer lists says so rather than "
      "wait", (tester) async {
    app = appWith(online: true);
    await open(tester, "gone");
    expect(
      find.text("This project is no longer available on that device."),
      findsOneWidget,
    );
  });

  testWidgets("it reads the device's settings, less what is on its disk", (
    tester,
  ) async {
    app = appWith(online: true);
    await open(tester, "work");
    expect(find.text("Asked on the desktop"), findsOneWidget);
    expect(find.text("Chats"), findsOneWidget);
    expect(find.text("Default round order"), findsOneWidget);
    expect(find.text("Memories"), findsOneWidget);
    for (final local in ["Path", "Workspace", "Instructions"]) {
      expect(find.text(local), findsNothing, reason: local);
    }
    expect(find.text("This project is stored on Desktop."), findsOneWidget);
  });

  group("its sandbox is the device's to enforce", () {
    final sandbox = settingSwitch("Sandbox");

    testWidgets("one that enforces it offers it here, where nothing does", (
      tester,
    ) async {
      app = appWith(online: true, sandboxed: true);
      await open(tester, "work");
      expect(sandbox, findsOneWidget);
      expect(find.text("System temp folders"), findsOneWidget);
    });

    testWidgets("one that does not offers nothing, wherever it is opened", (
      tester,
    ) async {
      app = appWith(
        online: true,
        sandboxed: false,
        hostConfinement: Confinement.landlock,
      );
      await open(tester, "work");
      expect(sandbox, findsNothing);
      expect(find.text("System temp folders"), findsNothing);
      // Its commands section is still there; its rules are its own to add.
      expect(find.text("Commands"), findsOneWidget);
      expect(find.text("Add rule"), findsNothing);
    });

    testWidgets("one too old to say keeps it", (tester) async {
      app = appWith(online: true);
      await open(tester, "work");
      expect(sandbox, findsOneWidget);
    });
  });

  testWidgets("its skills are the device's, shown and not changed", (
    tester,
  ) async {
    app = appWith(online: true);
    await open(tester, "work");
    expect(
      find.descendant(
        of: find.widgetWithText(ListTile, "Skills"),
        matching: find.text("1"),
      ),
      findsOneWidget,
    );
  });

  testWidgets("with the device away it is read, not written", (tester) async {
    app = appWith(online: false);
    await open(tester, "work");
    expect(
      find.text("Desktop is offline. Reconnect it to change these settings."),
      findsOneWidget,
    );
    expect(find.text("Asked on the desktop"), findsOneWidget);
    for (final row in ["Omada", "Project name", "Delete Project"]) {
      expect(
        tester
            .widgetList<AbsorbPointer>(
              find.ancestor(
                of: find.text(row),
                matching: find.byType(AbsorbPointer),
              ),
            )
            .any((a) => a.absorbing),
        isTrue,
        reason: row,
      );
    }
  });

  testWidgets("with the device away and a chat of it kept, what the two share "
      "can be changed", (tester) async {
    app = appWith(online: false, kept: true);
    await open(tester, "work");
    expect(
      find.text(
        "Desktop is offline. Your changes will sync when it reconnects.",
      ),
      findsOneWidget,
    );
    expect(
      tester
          .widget<ResettableSwitch>(
            find.widgetWithText(ResettableSwitch, "Omada"),
          )
          .enabled,
      isTrue,
    );
    expect(find.text("Omada").hitTestable(), findsOneWidget);
    for (final row in ["Skills", "Commands", "Memories", "Delete Project"]) {
      expect(find.text(row), findsNothing, reason: row);
    }
  });

  testWidgets("the sidebar opens it from that device's project", (
    tester,
  ) async {
    app = appWith(online: true);
    app.container.read(selectedProjectProvider.notifier).select(work);
    await app.pump(tester, Sidebar(data: app.sidebarData));
    await settleIo(tester);

    await tester.tap(find.byTooltip("Project settings"));
    await settleIo(tester);
    expect(find.byType(ProjectSettingsPage), findsOneWidget);
  });

  testWidgets("the new-project page offers no folder for a paired device", (
    tester,
  ) async {
    app = TestApp.create(
      shell: FakeShell(
        (_) => ok(""),
        folders: const HostProjectFolders(
          UnavailableShell(),
          LocalFileSystem(),
        ),
      ),
      remotes: [entry(online: true, kept: false)],
      remoteProjects: {work: RemoteProject()},
    );
    app.container.read(selectedProjectProvider.notifier).select(work);
    await app.pump(tester, Sidebar(data: app.sidebarData));
    await settleIo(tester);

    await tester.tap(find.byTooltip("Switch project"));
    await settleIo(tester);
    await tester.tap(find.text("New Project"));
    await settleIo(tester);
    expect(find.text("Project folder"), findsNothing);
  });

  testWidgets("the sidebar heads its chats as it does this device's", (
    tester,
  ) async {
    RemoteChatEntry chat(String id, {bool pinned = false}) => RemoteChatEntry(
      chatId: id,
      deviceId: "device-1",
      deviceName: "Desktop",
      state: ChatState(
        id: id,
        title: id,
        project: "work",
        pinned: pinned,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      ),
      online: true,
    );
    app = TestApp.create(
      remotes: [chat("loose"), chat("kept to hand", pinned: true)],
    );
    app.container.read(selectedProjectProvider.notifier).select(work);
    await app.pump(tester, Sidebar(data: app.sidebarData));
    await settleIo(tester);

    final headings = tester
        .widgetList<ListHeading>(find.byType(ListHeading))
        .map((h) => h.text)
        .toList();
    expect(headings, [pinnedHeading.english, "Today"]);
    expect(
      tester.getTopLeft(find.text("kept to hand")).dy,
      lessThan(tester.getTopLeft(find.text("Today")).dy),
    );
  });

  group("with its device gone", () {
    Future<void> disconnect(
      WidgetTester tester, {
      required bool kept,
      String reading = "remote-1",
    }) async {
      app = appWith(online: true, kept: kept);
      app.listDevicesApart();
      final container = app.container
        ..listen(placeSelectedProjectProvider, (_, _) {});
      container.read(selectedProjectProvider.notifier).select(work);
      container.read(selectedChatIdProvider.notifier).select(reading);
      await app.pump(tester, Sidebar(data: app.sidebarData));

      final remotes =
          container.read(remoteChatsProvider.notifier) as FakeRemoteChats;
      remotes.set([entry(online: false, kept: kept)]);
      (container.read(syncPeersProvider.notifier) as FakePairedDevices).set({
        "device-1": PeerState(
          deviceId: "device-1",
          name: "Desktop",
          status: PeerStatus.offline,
        ),
      });
      await settleIo(tester);
    }

    testWidgets("a project stays while a chat of it is read, and New chat "
        "leaves it for this device's", (tester) async {
      await disconnect(tester, kept: false);
      expect(app.container.read(selectedProjectProvider), work);

      expect(find.text("Desktop · work"), findsOneWidget);
      await tester.tap(find.byTooltip("New chat"));
      await settleIo(tester);
      expect(app.container.read(selectedProjectProvider), localProject(null));
      expect(find.text("Desktop · work"), findsNothing);
    });

    testWidgets("a project is left, and this device's chat on screen is not", (
      tester,
    ) async {
      await disconnect(tester, kept: false, reading: "local-1");
      expect(app.container.read(selectedProjectProvider), localProject(null));
      expect(app.container.read(selectedChatIdProvider), "local-1");
    });

    testWidgets("one with a chat kept here stays selected", (tester) async {
      await disconnect(tester, kept: true);
      app.container.read(selectedChatIdProvider.notifier).select(null);
      await settleIo(tester);
      expect(app.container.read(selectedProjectProvider), work);
    });
  });

  test("every project a device names is listed, mirrored or not", () {
    final entries = remoteEntries(
      AppLanguage.english.translations,
      const [],
      {
        "device-1": ["work"],
      },
      {
        "device-1": PeerState(
          deviceId: "device-1",
          name: "Desktop",
          status: PeerStatus.online,
        ),
      },
    );
    final labels = [for (final e in entries) e.label];

    expect(labels, containsAll(["Desktop", "Desktop · work"]));
    expect(entries.firstWhere((e) => e.label == "Desktop · work").scope, work);
  });

  test(
    "a kept chat's project is listed before its device says what it has",
    () {
      final entries = remoteEntries(
        AppLanguage.english.translations,
        [
          RemoteChatEntry(
            chatId: "a",
            deviceId: "device-1",
            deviceName: "Desktop",
            state: makeState("a").copyWith(project: "work"),
            online: true,
            kept: true,
          ),
        ],
        const {},
        {
          "device-1": PeerState(
            deviceId: "device-1",
            name: "Desktop",
            status: PeerStatus.online,
          ),
        },
      );
      expect([for (final e in entries) e.scope], [work]);
    },
  );

  test("a device away lists only the projects with a chat kept here, and the "
      "one being read", () {
    RemoteChatEntry chat(String id, String project, {bool kept = false}) =>
        RemoteChatEntry(
          chatId: id,
          deviceId: "device-1",
          deviceName: "Desktop",
          state: makeState(id).copyWith(project: project),
          online: false,
          kept: kept,
          local: kept,
        );
    app = TestApp.create(
      remotes: [
        chat("a", "kept", kept: true),
        chat("b", "read"),
        chat("c", "other"),
      ],
    );
    List<String?> listed() => [
      for (final entry in app.container.read(remoteEntriesProvider))
        entry.scope.project,
    ];
    expect(listed(), ["kept"]);

    app.container.read(selectedChatIdProvider.notifier).select("b");
    expect(listed(), ["kept", "read"]);
  });
}
