import "package:entoli_app/app/new_chat_session.dart"
    show newChatDraftProvider, newChatSessionProvider;
import "package:entoli_app/app/project_groups.dart";
import "package:entoli_app/app/remote_projects.dart" show RemoteEntry;
import "package:entoli_app/data/sync/peers.dart" show PeerState, PeerStatus;
import "package:entoli_app/data/sync/sync_hub.dart" show RemoteChatEntry;
import "package:entoli_app/ui/chat/chat_page.dart";
import "package:entoli_app/ui/chat/widgets/composer.dart";
import "package:entoli_app/ui/chat/widgets/new_chat_device.dart"
    show NewChatDevicePicker;
import "package:entoli_app/providers.dart"
    show projectListProvider, remoteChatsProvider, syncPeersProvider;
import "package:entoli_app/ui/selection.dart";
import "package:entoli_app/ui/sidebar/project_settings_page.dart";
import "package:entoli_app/ui/sidebar/sidebar.dart";
import "package:entoli_app/ui/widgets/chip_row.dart";
import "package:entoli_core/model/models.dart" show ChatState;
import "package:entoli_core/model/project.dart";
import "package:entoli_core/view/chat/widgets/omada_separator.dart";
import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";

import "../fakes.dart";
import "../harness.dart";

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

    RemoteChatEntry mirror(
      String id,
      String? project, {
      String device = "desk",
      String name = "Desktop",
      bool online = true,
      bool kept = false,
    }) => RemoteChatEntry(
      chatId: id,
      deviceId: device,
      deviceName: name,
      state: makeState(id, project: project),
      online: online,
      kept: kept,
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
      await app.pump(tester, Scaffold(body: Sidebar(data: app.sidebarData)));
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
      await app.pump(tester, Scaffold(body: Sidebar(data: app.sidebarData)));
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
      await app.pump(tester, Scaffold(body: Sidebar(data: app.sidebarData)));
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
        await app.pump(tester, Scaffold(body: Sidebar(data: app.sidebarData)));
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

    group("the new-chat screen's device", () {
      Future<void> open(WidgetTester tester) async {
        await app.pump(tester, const ChatPage(), settle: false);
        await settleUntil(
          tester,
          () =>
              tester.any(find.byType(Composer)) &&
              app.container.read(projectListProvider).value != null,
          what: "the new-chat screen",
        );
      }

      Finder badgeChip(String name) => find.widgetWithText(ChoiceChip, name);

      Future<void> badge(WidgetTester tester, String name) async {
        final chip = badgeChip(name);
        await tester.ensureVisible(chip);
        await tester.tap(chip);
        await tester.pumpAndSettle();
      }

      /// Makes [name] and opens the screen on it.
      Future<void> openWork(WidgetTester tester, String name) async {
        await io(tester, () => app.repo.createProject(name));
        await open(tester);
        await badge(tester, name);
      }

      Finder inPicker(Finder matching) => find.descendant(
        of: find.byType(NewChatDevicePicker),
        matching: matching,
      );

      Future<void> openMenu(WidgetTester tester) async {
        await tester.tap(inPicker(find.byType(ActionChip)));
        await tester.pumpAndSettle();
      }

      ProjectRef place() =>
          app.container.read(newChatSessionProvider).place.value;

      Finder menuItem(String label) => find.ancestor(
        of: find.text(label),
        matching: find.byType(CheckedPopupMenuItem<ProjectRef>),
      );

      void expectChip(String label) => expect(
        inPicker(find.widgetWithText(ActionChip, label)),
        findsOneWidget,
      );

      /// A project only a paired device has names it, with nothing to pick.
      void expectLabel(String label) {
        expect(inPicker(find.text(label)), findsOneWidget);
        expect(inPicker(find.byType(ActionChip)), findsNothing);
      }

      /// The picker draws no chip and no label — it is not there at all.
      void expectNothingToPick() {
        expect(inPicker(find.byType(ActionChip)), findsNothing);
        expect(inPicker(find.byType(Text)), findsNothing);
      }

      Future<void> pickDevice(WidgetTester tester, String label) async {
        await openMenu(tester);
        await tester.tap(menuItem(label));
        await tester.pumpAndSettle();
      }

      testWidgets("a project on two devices says where, and picks another", (
        tester,
      ) async {
        app = TestApp.create(remotes: [mirror("r1", "work")]);
        await io(tester, () => app.repo.createProject("work"));
        await open(tester);
        // A paired device has the default project too.
        expectChip("On this device");

        await badge(tester, "work");
        expectChip("On this device");

        await openMenu(tester);
        expect(find.text("This device"), findsOneWidget);
        expect(find.text("Desktop"), findsOneWidget);

        await tester.tap(menuItem("Desktop"));
        await tester.pumpAndSettle();

        expectChip("On Desktop");
        expect(place(), (device: "desk", project: "work"));
        // The sidebar keeps listing the project's home copy.
        expect(
          app.container.read(selectedProjectProvider),
          localProject("work"),
        );
      });

      testWidgets("a project only a paired device has says which device", (
        tester,
      ) async {
        app = TestApp.create(remotes: [mirror("r1", "play")]);
        await open(tester);
        await badge(tester, "play");

        expect(place(), (device: "desk", project: "play"));
        expectLabel("On Desktop");
      });

      for (final (what, remotes) in [
        (
          "a project on this device alone has no device to pick",
          <RemoteChatEntry>[],
        ),
        (
          "no device that is up leaves nothing to pick",
          [mirror("r1", "work", online: false, kept: true)],
        ),
      ]) {
        testWidgets(what, (tester) async {
          app = TestApp.create(remotes: remotes);
          await openWork(tester, "work");

          expect(badgeChip("work"), findsOneWidget);
          expectNothingToPick();
        });
      }

      testWidgets("with combined view off the devices' own badges choose", (
        tester,
      ) async {
        app = TestApp.create(remotes: [mirror("r1", "work")]);
        // Written, not awaited: the synchronous copy is updated on its first
        // line, and the real write only advances inside `io`.
        app.listDevicesApart();
        await io(tester, () => app.repo.createProject("work"));
        await open(tester);

        final chips = badgeChip("work");
        await tester.ensureVisible(chips.first);
        await tester.tap(chips.first);
        await tester.pumpAndSettle();
        expectNothingToPick();

        await tester.ensureVisible(chips.last);
        await tester.tap(chips.last);
        await tester.pumpAndSettle();
        expect(place(), (device: "desk", project: "work"));
        expectNothingToPick();
      });

      testWidgets(
        "a paired device that is away is offered but cannot be picked",
        (tester) async {
          app = TestApp.create(
            remotes: [
              mirror("r1", "work", online: false, kept: true),
              mirror("r2", "work", device: "phone", name: "Phone"),
            ],
          );
          await openWork(tester, "work");

          expectChip("On this device");
          await openMenu(tester);
          final item = menuItem("Desktop · offline");
          expect(
            tester.widget<CheckedPopupMenuItem<ProjectRef>>(item).enabled,
            isFalse,
          );

          await tester.tap(item);
          await tester.pumpAndSettle();
          // The menu stays up: the tap reached the item and was refused.
          expect(find.text("Phone"), findsOneWidget);
          expect(place(), localProject("work"));
        },
      );

      testWidgets(
        "a chat that exists with nothing said in it shows no device",
        (tester) async {
          app = TestApp.create(remotes: [mirror("r1", "work")]);
          final chat = await io(tester, () async {
            await app.repo.createProject("work");
            return app.seedChat(title: "fresh", project: "work");
          });
          app.container
              .read(selectedProjectProvider.notifier)
              .select(localProject("work"));
          app.container
              .read(selectedChatIdProvider.notifier)
              .select(chat.state.id);
          await app.pump(tester, const ChatPage(), settle: false);
          await pumpUntil(tester, find.byType(Composer));
          await settleIo(tester);

          // The badges are the page's; the device choice is the new chat's.
          expect(badgeChip("work"), findsOneWidget);
          expect(find.text("On this device"), findsNothing);
          expect(find.text("On Desktop"), findsNothing);
        },
      );

      testWidgets("the device goes back to this one when the project changes", (
        tester,
      ) async {
        app = TestApp.create(remotes: [mirror("r1", "work")]);
        await io(tester, () async {
          await app.repo.createProject("work");
          await app.repo.createProject("personal");
        });
        await open(tester);
        await badge(tester, "work");
        await pickDevice(tester, "Desktop");
        expectChip("On Desktop");

        await badge(tester, "personal");
        expect(place(), localProject("personal"));

        await badge(tester, "work");
        expect(place(), localProject("work"));
        expectChip("On this device");
      });

      testWidgets("a chosen device that goes away puts the place back here", (
        tester,
      ) async {
        app = TestApp.create(remotes: [mirror("r1", "work")]);
        await openWork(tester, "work");
        await pickDevice(tester, "Desktop");
        expect(place(), (device: "desk", project: "work"));

        // Away, with the project still listed for the chat kept here.
        (app.container.read(syncPeersProvider.notifier) as FakePairedDevices)
            .set({
              "desk": PeerState(
                deviceId: "desk",
                name: "Desktop",
                status: PeerStatus.offline,
              ),
            });
        (app.container.read(remoteChatsProvider.notifier) as FakeRemoteChats)
            .set([mirror("r1", "work", online: false, kept: true)]);
        await tester.pumpAndSettle();
        expect(place(), localProject("work"));
        expectNothingToPick();

        // Gone from the listing, there is no device left to offer.
        (app.container.read(remoteChatsProvider.notifier) as FakeRemoteChats)
            .set(const []);
        await tester.pumpAndSettle();
        expect(place(), localProject("work"));
        expectNothingToPick();
      });

      testWidgets(
        "a project only paired devices have goes to the copy that is up",
        (tester) async {
          app = TestApp.create(
            remotes: [
              mirror("r1", "art", online: false, kept: true),
              mirror("r2", "art", device: "phone", name: "Phone"),
            ],
          );
          await open(tester);
          // The badge selects the group's home, Desktop, which is away.
          await badge(tester, "art");

          expect(place(), (device: "phone", project: "art"));
          expectChip("On Phone");
        },
      );

      testWidgets("a project only away devices have shows no device", (
        tester,
      ) async {
        app = TestApp.create(
          remotes: [
            mirror("r1", "art", online: false, kept: true),
            mirror(
              "r2",
              "art",
              device: "phone",
              name: "Phone",
              online: false,
              kept: true,
            ),
          ],
        );
        await open(tester);
        await badge(tester, "art");

        expectNothingToPick();
      });

      testWidgets("picking the project again puts the place back on its home", (
        tester,
      ) async {
        app = TestApp.create(remotes: [mirror("r1", "work")]);
        await openWork(tester, "work");
        await pickDevice(tester, "Desktop");
        expect(place(), (device: "desk", project: "work"));

        app.container
            .read(selectedProjectProvider.notifier)
            .switchTo(localProject("work"));
        await tester.pumpAndSettle();

        expect(place(), localProject("work"));
        expectChip("On this device");
      });

      testWidgets(
        "selecting a paired copy leaves the place where the selection settles",
        (tester) async {
          app = TestApp.create(remotes: [mirror("r1", "work")]);
          await io(tester, () => app.repo.createProject("work"));
          app.container.listen(placeSelectedProjectProvider, (_, _) {});
          await open(tester);
          await badge(tester, "work");

          app.container.read(selectedProjectProvider.notifier).select((
            device: "desk",
            project: "work",
          ));
          await tester.pumpAndSettle();

          expect(
            app.container.read(selectedProjectProvider),
            localProject("work"),
          );
          expect(place(), localProject("work"));
          expectChip("On this device");
        },
      );

      testWidgets(
        "the menus see where the new-chat screen would make the chat",
        (tester) async {
          app = TestApp.create(remotes: [mirror("r1", "work")]);
          await openWork(tester, "work");
          expect(
            app.container.read(newChatDraftProvider)?.place,
            localProject("work"),
          );

          await pickDevice(tester, "Desktop");
          expect(app.container.read(newChatDraftProvider)?.place, (
            device: "desk",
            project: "work",
          ));

          // A chat open leaves no new-chat screen, and so no draft to read.
          final chat = await io(tester, () => app.seedChat(project: "work"));
          app.container
              .read(selectedChatIdProvider.notifier)
              .select(chat.state.id);
          await settleIo(tester);
          expect(app.container.read(newChatDraftProvider), isNull);
        },
      );

      testWidgets("the picker sits centered under the project chips", (
        tester,
      ) async {
        app = TestApp.create(remotes: [mirror("r1", "work")]);
        await openWork(tester, "work");
        expectChip("On this device");

        final chip = inPicker(find.byType(ActionChip));
        final row = find.byType(ChipRow).first;
        expect(tester.getCenter(chip).dx, closeTo(tester.getCenter(row).dx, 1));
        expect(
          tester.getTopLeft(chip).dy,
          greaterThan(tester.getBottomLeft(row).dy),
        );
      });

      testWidgets("the picker eases in and out rather than snapping", (
        tester,
      ) async {
        app = TestApp.create(
          remotes: [mirror("r1", "work", online: false, kept: true)],
        );
        await openWork(tester, "work");
        expectNothingToPick();

        void desk(PeerStatus status) =>
            (app.container.read(syncPeersProvider.notifier)
                    as FakePairedDevices)
                .set({
                  "desk": PeerState(
                    deviceId: "desk",
                    name: "Desktop",
                    status: status,
                  ),
                });
        double pickerHeight() =>
            tester.getSize(find.byType(NewChatDevicePicker)).height;
        const halfway = Duration(milliseconds: 100);

        desk(PeerStatus.online);
        await tester.pump();
        final closed = pickerHeight();
        await tester.pump(halfway);
        final opening = pickerHeight();
        await tester.pumpAndSettle();
        final open = pickerHeight();
        expect(closed, 0);
        expect(open, greaterThan(0));
        expect(opening, inExclusiveRange(closed, open));

        desk(PeerStatus.offline);
        await tester.pump();
        final stillOpen = pickerHeight();
        await tester.pump(halfway);
        final closing = pickerHeight();
        await tester.pumpAndSettle();
        expect(stillOpen, open);
        expect(closing, inExclusiveRange(0, open));
        expect(pickerHeight(), 0);
      });
    });
  });
}
