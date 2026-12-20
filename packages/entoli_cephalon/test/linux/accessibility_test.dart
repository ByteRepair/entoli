import "package:dbus/dbus.dart";
import "package:entoli_cephalon/src/linux/accessibility.dart";
import "package:flutter_test/flutter_test.dart";

import "fakes.dart";

const _active = 1;
const _showing = 25;
const _root = "/org/a11y/atspi/accessible/root";

/// An application whose one window holds a button under every point.
class _App {
  _App(this.client)
    : button = FakeAccessible(
        "/button",
        interfaces: const [
          "org.a11y.atspi.Accessible",
          "org.a11y.atspi.Component",
          "org.a11y.atspi.Action",
        ],
        actions: const ["focus", "click"],
      ) {
    window = FakeAccessible(
      "/window",
      states: const {_active, _showing},
      atPoint: (name: client.uniqueName, path: button.path),
    );
  }

  final DBusClient client;
  final FakeAccessible button;
  late final FakeAccessible window;

  AccessibleRef get root =>
      (name: client.uniqueName, path: DBusObjectPath(_root));

  Future<void> register() async {
    await client.registerObject(
      FakeAccessible(
        _root,
        children: [(name: client.uniqueName, path: window.path)],
      ),
    );
    await client.registerObject(window);
    await client.registerObject(button);
  }
}

void main() {
  late TestBus bus;

  setUp(() async => bus = await TestBus.start());
  tearDown(() => bus.close());

  test("clicks the element at a point by its click action, never Entoli's "
      "own", () async {
    final ours = _App(await bus.connect());
    final other = _App(await bus.connect());
    await ours.register();
    await other.register();
    final registry = await bus.connect("org.a11y.atspi.Registry");
    // Entoli's window listed first, and active too.
    await registry.registerObject(
      FakeAccessible(_root, children: [ours.root, other.root]),
    );
    final accessibility = Accessibility(
      await bus.connect(),
      bus: await bus.connect(),
      pidOf: (name) async => name == ours.client.uniqueName ? 100 : 200,
      ownPid: 100,
    );

    expect(await accessibility.clickableAt(40, 50), isNotNull);
    expect(other.button.done, isEmpty);
    expect(await accessibility.click(40, 50), isTrue);
    expect(other.button.done, [1]);
    expect(ours.button.done, isEmpty);
  });

  test("an application that hung is passed over, and a press it never "
      "answers is not pressed again", () async {
    final hung = _App(await bus.connect());
    final app = _App(await bus.connect());
    await hung.register();
    await app.register();
    hung.window.hangs = const {"GetState"};
    app.button.hangs = const {"DoAction"};
    final registry = await bus.connect("org.a11y.atspi.Registry");
    await registry.registerObject(
      FakeAccessible(_root, children: [hung.root, app.root]),
    );
    final accessibility = Accessibility(
      await bus.connect(),
      bus: await bus.connect(),
      pidOf: (name) async => 200,
      ownPid: 100,
    );

    expect(await accessibility.click(40, 50), isTrue);
    expect(app.button.done, [1]);
    expect(hung.button.done, isEmpty);
  });

  test("passes over an application whose process it cannot tell", () async {
    final app = _App(await bus.connect());
    await app.register();
    final registry = await bus.connect("org.a11y.atspi.Registry");
    await registry.registerObject(FakeAccessible(_root, children: [app.root]));
    final accessibility = Accessibility(
      await bus.connect(),
      bus: await bus.connect(),
      pidOf: (name) async => null,
      ownPid: 100,
    );

    expect(await accessibility.click(40, 50), isFalse);
    expect(app.button.done, isEmpty);
  });

  test(
    "asks each application's process once, and again after a failure",
    () async {
      final app = _App(await bus.connect());
      final failing = _App(await bus.connect());
      await app.register();
      await failing.register();
      final registry = await bus.connect("org.a11y.atspi.Registry");
      await registry.registerObject(
        FakeAccessible(_root, children: [failing.root, app.root]),
      );
      final asked = <String>[];
      final accessibility = Accessibility(
        await bus.connect(),
        bus: await bus.connect(),
        pidOf: (name) async {
          asked.add(name);
          if (name == failing.client.uniqueName) throw StateError("gone");
          return 200;
        },
        ownPid: 100,
      );

      expect(await accessibility.click(40, 50), isTrue);
      expect(await accessibility.click(40, 50), isTrue);
      expect(app.button.done, [1, 1]);
      expect(failing.button.done, isEmpty);
      expect(asked, [
        failing.client.uniqueName,
        app.client.uniqueName,
        failing.client.uniqueName,
      ]);
    },
  );
}
