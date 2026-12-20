import "dart:async";
import "dart:io";

import "package:dbus/dbus.dart";
import "package:entoli_cephalon/src/linux/accessibility.dart";
import "package:entoli_cephalon/src/linux/linux_cephalon.dart";
import "package:entoli_cephalon/src/linux/linux_host.dart";
import "package:entoli_cephalon/src/linux/portal.dart";
import "package:entoli_cephalon/src/linux/portal_hotkey.dart";
import "package:entoli_cephalon/src/linux/remote_pointer.dart";
import "package:entoli_core/model/cephalon/desktop_host.dart";
import "package:flutter_test/flutter_test.dart";

import "fakes.dart";

void main() {
  late TestBus bus;
  late FakePortal fake;
  late Portal portal;
  late List<String> log;
  late FakeNative native;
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
    native = FakeNative(log);
    host = LinuxDesktopHost(
      portal: portal,
      native: native,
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
      await expectLater(
        host.capture(),
        throwsA(isA<DesktopFailure>().having((e) => e.code, "code", "denied")),
      );
      expect(log, ["hide", "screenshot", "show"]);
    });

    test("crops a monitor out of the screenshot in fractions", () async {
      native.monitors = const [
        DesktopDisplay(
          id: 0,
          bounds: DesktopRect(0, 0, 1000, 500),
          scale: 1,
          primary: true,
        ),
        DesktopDisplay(id: 1, bounds: DesktopRect(1000, 0, 500, 500), scale: 1),
      ];
      final dir = await Directory.systemTemp.createTemp("cephalon_shot");
      addTearDown(() => dir.delete(recursive: true));
      final file = File("${dir.path}/shot.png")..writeAsBytesSync([1]);
      fake.uri = file.uri.toString();

      await host.capture(display: 1);

      final crop = native.crop!;
      expect(crop.left, closeTo(1000 / 1500, 1e-9));
      expect(crop.top, 0);
      expect(crop.width, closeTo(500 / 1500, 1e-9));
      expect(crop.height, 1);
    });
  });

  group("the real pointer", () {
    test("is known to be needed before anything is tried", () async {
      expect(
        await host.onlyRealPointer(
          const PointerClick(10, 20, MouseButton.left),
        ),
        isTrue,
      );
      expect(await host.onlyRealPointer(const KeyPress("enter")), isTrue);
      expect(await host.onlyRealPointer(const PointerMove(10, 20)), isFalse);
      expect(fake.calls.where((c) => c.startsWith("RemoteDesktop.")), isEmpty);
    });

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

    test("hides the bar for the action only, after the session's "
        "dialog", () async {
      await host.act(const KeyPress("enter"), allowed: {ActPath.realPointer});

      expect(log, [
        "Start",
        "hide",
        "NotifyKeyboardKeysym",
        "NotifyKeyboardKeysym",
        "show",
      ]);
    });

    test("shows the bar again when the action fails", () async {
      fake.failNotify = true;
      await expectLater(
        host.act(const TypeText("a"), allowed: {ActPath.realPointer}),
        throwsA(isA<DBusMethodResponseException>()),
      );
      expect(log.last, "show");
    });

    test("moves the real pointer when it is allowed", () async {
      await host.act(const PointerMove(10, 20));
      expect(touchedRemoteDesktop(), isFalse);

      await host.act(
        const PointerMove(10, 20),
        allowed: {...ActPath.background, ActPath.realPointer},
      );
      expect(log, contains("NotifyPointerMotionAbsolute"));
    });

    test("sends nothing when stopped during the session's dialog, nor "
        "keeps the session", () async {
      final answer = fake.hold["RemoteDesktop.Start"] = Completer();
      final acting = host.act(
        const PointerClick(1, 2, MouseButton.left),
        allowed: {ActPath.realPointer},
      );
      while (!fake.calls.contains("RemoteDesktop.Start")) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      await host.releaseAll();
      answer.complete();

      await expectLater(acting, throwsA(isA<RemotePointerStopped>()));
      expect(log, ["Start"]);

      await host.act(const KeyPress("a"), allowed: {ActPath.realPointer});
      expect(
        fake.calls.where((call) => call == "RemoteDesktop.CreateSession"),
        hasLength(2),
      );
    });

    test("lets go of a key still on its way when stopped", () async {
      final answer = fake.hold["RemoteDesktop.NotifyKeyboardKeysym"] =
          Completer();
      final acting = host.act(
        const KeyPress("a", hold: true),
        allowed: {ActPath.realPointer},
      );
      while (!log.contains("NotifyKeyboardKeysym")) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      final releasing = host.releaseAll();
      answer.complete();
      await acting;
      await releasing;

      final keys = log.where((entry) => entry == "NotifyKeyboardKeysym");
      expect(keys, hasLength(2));
      expect(
        fake.args["RemoteDesktop.NotifyKeyboardKeysym"]!.last,
        const DBusUint32(0),
      );
    });

    test("ends its session safely, twice or never begun", () async {
      await host.end();
      await host.act(const KeyPress("a"), allowed: {ActPath.realPointer});
      await host.end();
      await host.end();
    });
  });

  test("on Wayland nothing is looked for in the accessibility "
      "tree", () async {
    final wayland = LinuxDesktopHost(
      portal: portal,
      native: native,
      accessibility: null,
      settle: Duration.zero,
    );
    const click = PointerClick(10, 20, MouseButton.left);

    expect(await wayland.onlyRealPointer(click), isTrue);
    await expectLater(wayland.act(click), throwsA(isA<NeedsRealPointer>()));
    expect((await wayland.permissions()).input, isTrue);

    expect(LinuxCephalon.onWayland({"WAYLAND_DISPLAY": "wayland-0"}), isTrue);
    expect(LinuxCephalon.onWayland({"XDG_SESSION_TYPE": "x11"}), isFalse);
  });

  group("the session bus", () {
    late Directory dir;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp("cephalon_bus");
    });
    tearDown(() => dir.delete(recursive: true));

    String? address(Map<String, String> environment) =>
        LinuxCephalon.sessionBusAddress(environment);

    test("is found by its socket in the runtime directory", () {
      expect(address({"XDG_RUNTIME_DIR": dir.path}), isNull);
      File("${dir.path}/bus").writeAsStringSync("");
      expect(
        address({"XDG_RUNTIME_DIR": dir.path}),
        "unix:path=${dir.path}/bus",
      );
      expect(address({}), isNull);
    });

    test("is the given address where its socket is there", () {
      final missing = "unix:path=${dir.path}/none";
      expect(address({"DBUS_SESSION_BUS_ADDRESS": missing}), isNull);
      File("${dir.path}/bus").writeAsStringSync("");
      final given = "$missing;unix:path=${dir.path}/bus,guid=1";
      expect(address({"DBUS_SESSION_BUS_ADDRESS": given}), given);
    });

    test("is taken on trust where no file can be looked for", () {
      for (final given in ["unix:abstract=/tmp/dbus-x", "tcp:host=h,port=1"]) {
        expect(address({"DBUS_SESSION_BUS_ADDRESS": given}), given);
      }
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
