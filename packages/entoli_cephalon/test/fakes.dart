import "dart:async";
import "dart:convert";
import "package:entoli_core/model/cephalon/desktop_host.dart";
import "package:entoli_core/model/live_voice.dart";
import "package:flutter/foundation.dart";
import "package:web_socket_channel/web_socket_channel.dart";

/// A display of 1000 by 500 points, shot at twice that in pixels.
const display = DesktopDisplay(
  id: 1,
  bounds: DesktopRect(0, 0, 1000, 500),
  scale: 2,
  primary: true,
);

DesktopPicture pictureOf([DesktopDisplay of = display, int at = 0]) =>
    DesktopPicture(
      jpeg: Uint8List.fromList([at]),
      width: 2000,
      height: 1000,
      display: of,
      capturedAt: DateTime(2026),
    );

/// A desktop that writes down everything done to it, in order.
class FakeHost implements DesktopHost {
  final log = <String>[];

  /// The paths each action was let take, in order.
  final paths = <Set<ActPath>>[];
  var screens = [display];
  var displaysAsked = 0;

  /// Whether an action takes the real pointer to do.
  var needsRealPointer = false;

  /// Whether the pointer cannot be moved.
  var failsMoves = false;

  /// Whether it can say so before the action is tried.
  var foresees = false;
  var captures = 0;
  final frameFeed = StreamController<DesktopPicture>.broadcast();
  ({int? maxWidth, double fps})? framesAsked;

  @override
  late final ghost = FakeGhost(log);

  @override
  Future<List<DesktopDisplay>> displays() async {
    displaysAsked++;
    return screens;
  }

  @override
  Future<DesktopPicture> capture({int? display, int? maxWidth}) async =>
      pictureOf(screens.first, ++captures);

  @override
  Stream<DesktopPicture> frames({int? display, int? maxWidth, double fps = 1}) {
    framesAsked = (maxWidth: maxWidth, fps: fps);
    return frameFeed.stream;
  }

  @override
  Future<ActPath> act(
    DesktopAction action, {
    Set<ActPath> allowed = ActPath.background,
  }) async {
    if (failsMoves && action is PointerMove) throw StateError("stuck");
    paths.add(allowed);
    if (needsRealPointer && !allowed.contains(ActPath.realPointer)) {
      log.add("refused $action");
      throw NeedsRealPointer(action);
    }
    log.add("$action");
    return needsRealPointer || !allowed.contains(ActPath.targeted)
        ? ActPath.realPointer
        : ActPath.targeted;
  }

  @override
  Future<bool> onlyRealPointer(
    DesktopAction action, {
    Set<ActPath> allowed = ActPath.background,
  }) async => foresees && needsRealPointer;

  /// The actions done, without the cursor's moves.
  List<String> get acts =>
      log.where((line) => !line.startsWith("ghost")).toList();

  /// What it says is under the cursor.
  String? under;

  @override
  Future<String?> describe(double x, double y) async => under;

  @override
  Future<void> releaseAll() async => log.add("release all");

  @override
  Future<void> end() async => log.add("end");

  @override
  Future<DesktopPermissions> permissions() async =>
      const DesktopPermissions(screen: true, input: true);

  @override
  Future<void> request(DesktopPermission permission) async {}
}

class FakeGhost implements GhostCursor {
  FakeGhost(this.log);
  final List<String> log;

  @override
  Future<void> show() async => log.add("ghost show");

  @override
  Future<void> hide() async => log.add("ghost hide");

  @override
  Future<void> moveTo(
    double x,
    double y, {
    Duration over = Duration.zero,
  }) async => log.add("ghost $x,$y over ${over.inMilliseconds}");
}

/// The service's end of a live socket: [receive] is what it sends, and [sent]
/// what it was sent.
class FakeSocket implements WebSocketChannel {
  final sent = <Map<String, dynamic>>[];
  final _frames = StreamController<Object?>(sync: true);
  var closed = false;

  void receive(Map<String, dynamic> message) =>
      _frames.add(jsonEncode(message));

  Future<void> drop([String? reason]) {
    closeReason = reason;
    return _frames.close();
  }

  @override
  Stream<Object?> get stream => _frames.stream;

  @override
  late final WebSocketSink sink = _FakeSink(this);

  @override
  String? closeReason;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeSink implements WebSocketSink {
  _FakeSink(this._socket);
  final FakeSocket _socket;

  @override
  void add(Object? data) =>
      _socket.sent.add(jsonDecode(data! as String) as Map<String, dynamic>);

  @override
  Future<void> close([int? closeCode, String? closeReason]) {
    _socket.closed = true;
    return _socket.drop(closeReason);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeLiveAudio implements LiveAudio {
  final _heard = StreamController<Uint8List>();
  var microphone = false;
  bool? speaker;
  var closed = false;

  void hear(List<int> samples) => _heard.add(Uint8List.fromList(samples));

  @override
  final cancelsEcho = false;

  @override
  Future<void> open({bool speaker = true}) async => this.speaker = speaker;

  @override
  Stream<Uint8List> get heard => _heard.stream;

  @override
  Stream<bool> get speaking => const Stream.empty();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  final ValueNotifier<double> level = ValueNotifier(0);

  @override
  void setMicrophone(bool on) => microphone = on;

  @override
  Future<void> close() async => closed = true;
}

class FakeLiveDevices implements LiveDevices {
  FakeLiveDevices(this.audioDevice, this.dial);

  final FakeLiveAudio audioDevice;

  @override
  final LiveDial dial;

  @override
  LiveAudio audio() => audioDevice;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
