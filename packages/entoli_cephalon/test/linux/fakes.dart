import "dart:async";
import "dart:typed_data";

import "package:dbus/dbus.dart";
import "package:entoli_cephalon/src/linux/accessibility.dart";
import "package:entoli_cephalon/src/linux/linux_native.dart";
import "package:entoli_core/model/cephalon/desktop_host.dart";

/// A message bus of its own for one test, on a loopback port: a Unix
/// socket's path may be longer than the system allows under a temporary
/// directory.
class TestBus {
  TestBus._(this._server, this.address);

  static Future<TestBus> start() async {
    final server = DBusServer();
    final address = await server.listenAddress(
      DBusAddress.tcp("127.0.0.1", family: DBusAddressTcpFamily.ipv4),
    );
    return TestBus._(server, address);
  }

  final DBusServer _server;
  final DBusAddress address;
  final _clients = <DBusClient>[];

  /// A connection, named [name] where given. The uid is given since
  /// `package:dbus` reads it only on Linux.
  Future<DBusClient> connect([String? name]) async {
    final client = DBusClient(address, authClient: DBusAuthClient(uid: "0"));
    _clients.add(client);
    await client.requestName(name ?? "test.c${_clients.length}");
    return client;
  }

  Future<void> close() async {
    for (final client in _clients) {
      await client.close();
    }
    await _server.close();
  }
}

/// xdg-desktop-portal, answering each request through `Response` and
/// noting every call.
class FakePortal extends DBusObject {
  FakePortal({this.uri = "", this.screenshotResponse = 0, List<String>? log})
    : log = log ?? [],
      super(DBusObjectPath("/org/freedesktop/portal/desktop"));

  static final session = DBusObjectPath(
    "/org/freedesktop/portal/desktop/session/test/s1",
  );

  String uri;
  int screenshotResponse;
  final List<String> log;

  /// Calls named here wait for their completer before answering.
  final hold = <String, Completer<void>>{};

  /// Whether `Notify*` calls fail.
  bool failNotify = false;

  /// Every call, as `Interface.Method` with the interface's last part.
  final calls = <String>[];
  final args = <String, List<DBusValue>>{};

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall call) async {
    final name = "${call.interface!.split(".").last}.${call.name}";
    calls.add(name);
    args[name] = call.values;
    if (name == "RemoteDesktop.Start" || call.name.startsWith("Notify")) {
      log.add(call.name);
    }
    await hold[name]?.future;
    switch (name) {
      case "Screenshot.Screenshot":
        log.add("screenshot");
        return _respond(call, {
          "uri": DBusString(uri),
        }, code: screenshotResponse);
      case "RemoteDesktop.CreateSession" || "GlobalShortcuts.CreateSession":
        return _respond(call, {"session_handle": DBusString(session.value)});
      case "RemoteDesktop.SelectDevices" || "ScreenCast.SelectSources":
        return _respond(call, {});
      case "RemoteDesktop.Start":
        return _respond(call, {
          "devices": const DBusUint32(3),
          "restore_token": const DBusString("restore1"),
          "streams": DBusArray(DBusSignature("(ua{sv})"), [
            DBusStruct([
              const DBusUint32(42),
              DBusDict.stringVariant({
                "position": DBusStruct([
                  const DBusInt32(0),
                  const DBusInt32(0),
                ]),
                "size": DBusStruct([
                  const DBusInt32(1920),
                  const DBusInt32(1080),
                ]),
              }),
            ]),
          ]),
        });
      case "GlobalShortcuts.BindShortcuts":
        return _respond(call, {"shortcuts": call.values[1]});
      case _ when call.name.startsWith("Notify"):
        return failNotify
            ? DBusMethodErrorResponse.failed("no session")
            : DBusMethodSuccessResponse();
    }
    return DBusMethodErrorResponse.unknownMethod();
  }

  @override
  Future<DBusMethodResponse> getProperty(String interface, String name) async =>
      interface == "org.freedesktop.portal.Screenshot" && name == "version"
      ? DBusGetPropertyResponse(const DBusUint32(3))
      : DBusMethodErrorResponse.unknownProperty();

  /// Answers with the request's handle, and its results a moment later.
  DBusMethodResponse _respond(
    DBusMethodCall call,
    Map<String, DBusValue> results, {
    int code = 0,
  }) {
    final token = call.values.last.asStringVariantDict()["handle_token"]!;
    final sender = call.sender!.substring(1).replaceAll(".", "_");
    final handle = DBusObjectPath(
      "/org/freedesktop/portal/desktop/request/$sender/${token.asString()}",
    );
    Future<void>.delayed(const Duration(milliseconds: 5), () {
      return client!.emitSignal(
        path: handle,
        interface: "org.freedesktop.portal.Request",
        name: "Response",
        values: [DBusUint32(code), DBusDict.stringVariant(results)],
      );
    });
    return DBusMethodSuccessResponse([handle]);
  }
}

DBusValue _ref(AccessibleRef? ref) => DBusStruct([
  DBusString(ref?.name ?? ""),
  ref?.path ?? DBusObjectPath("/org/a11y/atspi/null"),
]);

/// One object of an AT-SPI tree.
class FakeAccessible extends DBusObject {
  FakeAccessible(
    String path, {
    this.children = const [],
    this.states = const {},
    this.interfaces = const ["org.a11y.atspi.Accessible"],
    this.atPoint,
    this.actions = const [],
    this.parent,
  }) : super(DBusObjectPath(path));

  List<AccessibleRef> children;
  final Set<int> states;
  final List<String> interfaces;
  final AccessibleRef? atPoint;
  final List<String> actions;
  final AccessibleRef? parent;

  /// The calls never answered, as by an application that has hung.
  var hangs = const <String>{};

  /// The indexes of the actions done.
  final done = <int>[];

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall call) async {
    if (hangs.contains(call.name)) {
      if (call.name == "DoAction") done.add(call.values.single.asInt32());
      return Completer<DBusMethodResponse>().future;
    }
    final DBusValue value;
    switch (call.name) {
      case "GetChildren":
        value = DBusArray(DBusSignature("(so)"), children.map(_ref));
      case "GetState":
        value = DBusArray.uint32([
          for (var word = 0; word < 2; word++)
            states
                .where((s) => s ~/ 32 == word)
                .fold(0, (bits, s) => bits | (1 << (s % 32))),
        ]);
      case "GetInterfaces":
        value = DBusArray.string(interfaces);
      case "Contains":
        value = const DBusBoolean(true);
      case "GetAccessibleAtPoint":
        value = _ref(atPoint);
      case "GetActions":
        value = DBusArray(DBusSignature("(sss)"), [
          for (final action in actions)
            DBusStruct([
              DBusString(action),
              const DBusString(""),
              const DBusString(""),
            ]),
        ]);
      case "DoAction":
        done.add(call.values.single.asInt32());
        value = const DBusBoolean(true);
      default:
        return DBusMethodErrorResponse.unknownMethod();
    }
    return DBusMethodSuccessResponse([value]);
  }

  @override
  Future<DBusMethodResponse> getProperty(String interface, String name) async =>
      name == "Parent"
      ? DBusGetPropertyResponse(_ref(parent))
      : DBusMethodErrorResponse.unknownProperty();
}

/// The GTK half, noting what it was asked in [log].
class FakeNative implements LinuxBar, LinuxCapture {
  FakeNative(this.log);

  final List<String> log;
  String? encodedPath;
  ({double x, double y})? ghost;
  List<DesktopDisplay> monitors = const [
    DesktopDisplay(
      id: 0,
      bounds: DesktopRect(0, 0, 1920, 1080),
      scale: 1,
      primary: true,
    ),
  ];

  @override
  Future<List<DesktopDisplay>> displays() async => monitors;

  Crop? crop;

  @override
  Future<EncodedPicture> encode(
    String path, {
    Crop crop = Crop.whole,
    int? maxWidth,
    ({double x, double y})? ghost,
  }) async {
    this.crop = crop;
    log.add("encode");
    encodedPath = path;
    this.ghost = ghost;
    return (jpeg: Uint8List.fromList([0xff, 0xd8]), width: 960, height: 540);
  }

  @override
  Future<void> hideForCapture() async => log.add("hide");

  @override
  Future<void> showAfterCapture() async => log.add("show");

  @override
  Future<void> enterBar(double height) async => log.add("enterBar");

  @override
  Future<void> leaveBar() async => log.add("leaveBar");

  @override
  Future<void> focusBar([String? token]) async => log.add("focusBar $token");
}
