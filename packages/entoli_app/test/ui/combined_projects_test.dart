import "package:entoli_app/app/project_groups.dart";
import "package:entoli_app/app/remote_projects.dart" show RemoteEntry;
import "package:entoli_app/data/sync/sync_hub.dart" show RemoteChatEntry;
import "package:entoli_app/ui/chat/chat_page.dart";
import "package:entoli_app/ui/chat/widgets/composer.dart";
import "package:entoli_app/providers.dart" show projectListProvider;
import "package:entoli_app/ui/selection.dart";
import "package:entoli_app/ui/sidebar/project_settings_page.dart";
import "package:entoli_app/ui/sidebar/sidebar.dart";
import "package:entoli_core/model/models.dart" show ChatState;
import "package:entoli_core/model/project.dart";
import "package:entoli_core/view/chat/widgets/omada_separator.dart";
import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";

import "../fakes.dart";
import "../harness.dart";

/// A disk whose chats cannot be listed.
class _UnreadableStore extends FakeChatStore {
  @override
  Future<List<ChatState>> list() async => throw StateError("no disk");
}

/// The combined project view: a project of one name is one project across
/// this device and the paired ones.
void main() {
  RemoteEntry remote(String device, String? project, {int count = 1}) => (
    scope: (device: device, project: project),
    device: device,
    label: "$device · $project",
    omada: false,
    count: count,
  );

  group("the listing", () {
    final remotes = [
      remote("desk", "work", count: 2),
      remote("phone", "work"),
      remote("desk", "Play"),
      remote("desk", "art"),
    ];

    test("folds the paired devices' projects into this device's by name", () {
      final listing = ProjectListing(
        named: ["work"],
        remotes: remotes,
        combined: true,
      );
      final work = listing.groups.firstWhere((g) => g.name == "work");

      expect(work.home, localProject("work"));
      expect(work.elsewhere, [
        (device: "desk", project: "work"),
        (device: "phone", project: "work"),
      ]);
      expect(work.holds((device: "phone", project: "work")), isTrue);
      expect(listing.apart, isEmpty);
      // Those only elsewhere come last, by name.
      expect(
        [for (final g in listing.groups.reversed.take(2)) g.name],
        ["Play", "art"],
      );
      expect(listing.groups.last.home, (device: "desk", project: "Play"));
    });

    test("apart, keeps each device's projects to their device", () {
      final listing = ProjectListing(
        named: ["work"],
        remotes: remotes,
        combined: false,
      );
      final work = listing.groupOf(localProject("work"));

      expect(work.elsewhere, isEmpty);
      expect(work.holds((device: "desk", project: "work")), isFalse);
      expect(listing.apart, hasLength(remotes.length));
      final there = listing.groupOf((device: "desk", project: "work"));
      expect(there.home, (device: "desk", project: "work"));
      expect(there.deviceName, "desk");
    });
  });

  group("where the selection goes", () {
    ProjectListing listing(List<RemoteEntry> remotes, {bool combined = true}) =>
        ProjectListing(named: ["work"], remotes: remotes, combined: combined);

    test("combined, a paired device's copy is this device's project", () {
      expect(
        listing([
          remote("desk", "work"),
        ]).placeOf((device: "desk", project: "work")),
        localProject("work"),
      );
    });

    test("combined, a name only paired devices have stays where picked, and "
        "moves to another of them once its device is gone", () {
      final both = listing([remote("desk", "art"), remote("phone", "art")]);
      expect(both.placeOf((device: "phone", project: "art")), (
        device: "phone",
        project: "art",
      ));
      expect(
        listing([
          remote("phone", "art"),
        ]).placeOf((device: "desk", project: "art")),
        (device: "phone", project: "art"),
      );
    });

    test("a paired device's project no device lists is left", () {
      expect(listing(const []).placeOf((device: "desk", project: "art")), null);
      expect(
        listing(
          const [],
          combined: false,
        ).placeOf((device: "desk", project: "art")),
        null,
      );
    });
  });

  group("on screen", () {
    late TestApp app;
    tearDown(() => app.dispose());

    RemoteChatEntry mirror(String id, String? project) => RemoteChatEntry(
      chatId: id,
      deviceId: "desk",
      deviceName: "Desktop",
      state: makeState(id, project: project),
      online: true,
    );

    group("selecting a paired device's project", () {
      const there = (device: "desk", project: "work");

      Future<ProjectRef> select({
        bool here = false,
        List<RemoteChatEntry> remotes = const [],
      }) async {
        app = TestApp.create(remotes: remotes);
        if (here) await app.repo.createProject("work");
        app.container.listen(placeSelectedProjectProvider, (_, _) {});
        await app.container.read(projectListProvider.future);
        app.container.read(selectedProjectProvider.notifier).select(there);
        return app.container.read(selectedProjectProvider);
      }

      test("selects this device's of its name", () async {
        expect(
          await select(here: true, remotes: [mirror("r1", "work")]),
          localProject("work"),
        );
      });

      test("stays on it where this one has none of the name", () async {
        expect(await select(remotes: [mirror("r1", "work")]), there);
      });

      test("stays on one its device has not listed yet", () async {
        expect(await select(), there);
      });
    });

    testWidgets("a project on two devices has its settings on each", (
      tester,
    ) async {
      app = TestApp.create(remotes: [mirror("r1", "work")]);
      await io(tester, () => app.repo.createProject("work"));
      app.container
          .read(selectedProjectProvider.notifier)
          .select(localProject("work"));
      await app.pump(tester, const Scaffold(body: Sidebar()));
      await pumpUntil(tester, find.text("Test chat r1"));

      await tester.tap(find.byTooltip("Project settings"));
      await settleIo(tester);
      expect(find.text("This device"), findsOneWidget);
      await tester.tap(find.byType(PopupMenuItem<ProjectRef>).last);
      await tester.pump();
      await pumpUntil(tester, find.byType(ProjectSettingsPage));

      final page = tester.widget<ProjectSettingsPage>(
        find.byType(ProjectSettingsPage),
      );
      expect((page.device, page.project), ("desk", "work"));
    });

    testWidgets("this device's chats failing to load is said over the paired "
        "devices'", (tester) async {
      app = TestApp.create(
        store: _UnreadableStore(),
        remotes: [mirror("r1", null)],
      );
      await app.pump(tester, const Scaffold(body: Sidebar()));
      await settleIo(tester);

      expect(find.textContaining("no disk"), findsOneWidget);
      expect(find.text("Test chat r1"), findsOneWidget);
    });

    testWidgets("the sidebar lists a project's chats from every device", (
      tester,
    ) async {
      app = TestApp.create(remotes: [mirror("r1", "work")]);
      await io(
        tester,
        () => app.seedChat(title: "On this one", project: "work"),
      );
      app.container
          .read(selectedProjectProvider.notifier)
          .select(localProject("work"));
      await app.pump(tester, const Scaffold(body: Sidebar()));
      // The paired device's chat is listed before this device's are read.
      await settleUntil(
        tester,
        () => tester.any(find.text("On this one")),
        what: "this device's chats",
      );

      expect(find.text("On this one"), findsOneWidget);
      expect(find.text("Test chat r1"), findsOneWidget);
      // Named for the project alone, not the device it was picked on.
      expect(find.text("Desktop · work"), findsNothing);
    });

    testWidgets("the start page has one badge per name, and no device lines", (
      tester,
    ) async {
      app = TestApp.create(
        remotes: [mirror("r1", "work"), mirror("r2", "play")],
      );
      await io(tester, () => app.seedChat(project: "work"));
      await app.pump(tester, const ChatPage(), settle: false);
      await settleUntil(
        tester,
        () =>
            tester.any(find.byType(Composer)) &&
            app.container.read(projectListProvider).value != null,
        what: "this device's projects",
      );

      expect(find.widgetWithText(ChoiceChip, "work"), findsOneWidget);
      expect(find.byType(ConversationSeparator), findsNothing);

      // A project only the desktop has is picked there.
      await tester.ensureVisible(find.widgetWithText(ChoiceChip, "play"));
      await tester.tap(find.widgetWithText(ChoiceChip, "play"));
      await tester.pumpAndSettle();
      expect(app.container.read(selectedProjectProvider), (
        device: "desk",
        project: "play",
      ));
    });

    for (final combined in [true, false]) {
      testWidgets("the switcher offers a paired device's chat, and opens it "
          "where the sidebar lists it (combined: $combined)", (tester) async {
        app = TestApp.create(remotes: [mirror("r1", "work")]);
        if (!combined) app.listDevicesApart();
        await app.pump(tester, const Scaffold(body: Sidebar()));
        await settleIo(tester);
        await tester.tap(find.byIcon(Icons.unfold_more));
        await settleIo(tester);

        await tester.tap(find.text("Test chat r1"));
        await settleIo(tester);
        expect(app.container.read(selectedChatIdProvider), "r1");
        expect(app.container.read(selectedProjectProvider), (
          device: "desk",
          project: "work",
        ));
      });
    }
  });
}
