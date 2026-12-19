import "dart:io";

import "package:dbus/dbus.dart";
import "package:entoli_cephalon/src/linux/accessibility.dart";
import "package:entoli_cephalon/src/linux/linux_host.dart";
import "package:entoli_cephalon/src/linux/portal.dart";
import "package:entoli_cephalon/src/linux/portal_hotkey.dart";
import "package:entoli_core/model/cephalon/desktop_host.dart";
import "package:flutter_test/flutter_test.dart";

import "fakes.dart";

void main() {
  late TestBus bus;
  late FakePortal fake;
  late Portal portal;
  late List<String> log;
  late LinuxDesktopHost host;

  setUp(() async {
    bus = await TestBus.start();
    log = [];
    fake = FakePortal(log: log);
    await (await bus.connect(Portal.name)).registerObject(fake);
    final session = await bus.connect();
    portal = Portal(session);
    // A desktop with no application in it.
    await (await bus.connect(
      "org.a11y.atspi.Registry",
    )).registerObject(FakeAccessible("/org/a11y/atspi/accessible/root"));
    host = LinuxDesktopHost(
      portal: portal,
      native: FakeNative(log),
      accessibility: Accessibility(session, bus: await bus.connect()),
      settle: Duration.zero,
    );
  });
  tearDown(() => bus.close());

  group("a capture", () {
    test("hides the bar for the screenshot, then reads and removes the "
        "file", () async {
      final dir = await Directory.systemTemp.createTemp("cephalon_shot");
      addTearDown(() => dir.delete(recursive: true));
      final file = File("${dir.path}/shot.png")..writeAsBytesSync([1]);
      fake.uri = file.uri.toString();
      await host.ghost.show();
      await host.ghost.moveTo(480, 270);

      final picture = await host.capture(maxWidth: 960);

      expect(log, ["hide", "screenshot", "show", "encode"]);
      final options = fake.args["Screenshot.Screenshot"]!.last
          .asStringVariantDict();
      expect(options["interactive"], const DBusBoolean(false));
      expect(picture.width, 960);
      expect(picture.display.id, 0);
      expect(file.existsSync(), isFalse);
    });

    test("fails as the portal's answer when the user refuses, the bar shown "
        "again", () async {
      fake.screenshotResponse = 1;
      await expectLater(host.capture(), throwsA(isA<PortalCancelled>()));
      expect(log, ["hide", "screenshot", "show"]);
    });
  });

  group("the real pointer", () {
    bool touchedRemoteDesktop() =>
        fake.calls.any((call) => call.startsWith("RemoteDesktop."));

    test("is not reached for unless allowed", () async {
      for (final action in const [
        PointerClick(10, 20, MouseButton.right),
        PointerClick(10, 20, MouseButton.left),
        PointerScroll(10, 20, dy: 3),
        KeyPress("enter"),
        TypeText("hi"),
      ]) {
        await expectLater(
          host.act(action),
          throwsA(isA<NeedsRealPointer>()),
          reason: "$action",
        );
      }
      expect(touchedRemoteDesktop(), isFalse);
    });

    test("clicks through a RemoteDesktop session once allowed", () async {
      final path = await host.act(
        const PointerClick(100, 200, MouseButton.left),
        allowed: {ActPath.realPointer},
      );

      expect(path, ActPath.realPointer);
      expect(fake.calls.where((call) => !call.startsWith("Registry.")), [
        "RemoteDesktop.CreateSession",
        "RemoteDesktop.SelectDevices",
        "ScreenCast.SelectSources",
        "RemoteDesktop.Start",
        "RemoteDesktop.NotifyPointerMotionAbsolute",
        "RemoteDesktop.NotifyPointerButton",
        "RemoteDesktop.NotifyPointerButton",
      ]);
      final devices = fake.args["RemoteDesktop.SelectDevices"]![1]
          .asStringVariantDict();
      expect(devices["persist_mode"], const DBusUint32(2));
      expect(devices["types"], const DBusUint32(3));
      final motion = fake.args["RemoteDesktop.NotifyPointerMotionAbsolute"]!;
      expect(motion.sublist(2), [
        const DBusUint32(42),
        const DBusDouble(100),
        const DBusDouble(200),
      ]);
      final button = fake.args["RemoteDesktop.NotifyPointerButton"]!;
      expect(button.sublist(2), [const DBusInt32(0x110), const DBusUint32(0)]);
    });
  });

  test("binds the shortcut as a portal trigger and hears it pressed", () async {
    final hotkey = PortalHotkey(
      portal,
      fallback: "ctrl+alt+space",
      describe: () => "Focus the bar",
    );
    await hotkey.register("ctrl+alt+space");

    final shortcut = fake.args["GlobalShortcuts.BindShortcuts"]![1]
        .asArray()
        .single
        .asStruct();
    expect(shortcut[0], const DBusString("focus-bar"));
    final properties = shortcut[1].asStringVariantDict();
    expect(properties["preferred_trigger"], const DBusString("CTRL+ALT+space"));
    expect(properties["description"], const DBusString("Focus the bar"));

    final pressed = hotkey.activated.first;
    await fake.client!.emitSignal(
      path: Portal.path,
      interface: "org.freedesktop.portal.GlobalShortcuts",
      name: "Activated",
      values: [
        FakePortal.session,
        const DBusString("focus-bar"),
        const DBusUint64(1),
        DBusDict.stringVariant({"activation_token": const DBusString("t1")}),
      ],
    );
    await pressed.timeout(const Duration(seconds: 5));
    expect(hotkey.takeActivationToken(), "t1");
    await hotkey.unregister();
  });
}
