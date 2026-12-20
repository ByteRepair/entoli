import "dart:async";

import "package:entoli_core/model/cephalon/cephalon_window.dart";
import "package:entoli_core/model/cephalon/desktop_host.dart";

import "cephalon_api.g.dart";
import "native_failure.dart";

/// The one receiver of what the native half calls back with: frames and the
/// shortcut. Pigeon takes a single handler per API.
class CephalonCallbacks implements CephalonFlutterApi {
  CephalonCallbacks() {
    CephalonFlutterApi.setUp(this);
  }

  final _frames = StreamController<CephalonPicture>.broadcast();
  final _hotkey = StreamController<void>.broadcast();

  Stream<CephalonPicture> get frames => _frames.stream;
  Stream<void> get hotkeys => _hotkey.stream;

  @override
  void frame(CephalonPicture picture) => _frames.add(picture);

  @override
  void frameError(String message) =>
      _frames.addError(DesktopFailure("capture", message));

  @override
  void hotkey() => _hotkey.add(null);
}

/// A [DesktopHost] whose every call is the native half's.
class ChannelDesktopHost implements DesktopHost {
  ChannelDesktopHost(
    this._api,
    CephalonCallbacks callbacks, {
    this._chordsTakeRealPointer = false,
  }) : ghost = ChannelGhost(_api),
       _feed = _FrameFeed(_api, callbacks);

  final CephalonHostApi _api;
  final _FrameFeed _feed;

  /// Windows cannot post a chord to an app: a message holds no modifier down.
  final bool _chordsTakeRealPointer;

  @override
  final ChannelGhost ghost;

  @override
  bool get available => true;

  @override
  Future<List<DesktopDisplay>> displays() async => [
    for (final display in await _api.displays().orDesktopFailure)
      displayOf(display),
  ];

  @override
  Future<DesktopPicture> capture({int? display, int? maxWidth}) async =>
      pictureOf(await _api.capture(display, maxWidth).orDesktopFailure);

  @override
  Stream<DesktopPicture> frames({
    int? display,
    int? maxWidth,
    double fps = 1,
  }) => _feed.listen(display, maxWidth, fps);

  @override
  Future<ActPath> act(
    DesktopAction action, {
    Set<ActPath> allowed = ActPath.background,
  }) async {
    try {
      final path = await _api.act(actionOf(action), [
        for (final path in allowed) pathOf(path),
      ]).orDesktopFailure;
      return actPathOf(path);
    } on DesktopFailure catch (e) {
      if (e.code == "needsRealPointer") throw NeedsRealPointer(action);
      rethrow;
    }
  }

  @override
  Future<bool> onlyRealPointer(
    DesktopAction action, {
    Set<ActPath> allowed = ActPath.background,
  }) async =>
      _chordsTakeRealPointer &&
      action is KeyPress &&
      action.key.contains(_chord);

  static final _chord = RegExp(r".\+.");

  @override
  Future<String?> describe(double x, double y) =>
      _api.describe(x, y).orDesktopFailure;

  @override
  Future<void> releaseAll() => _api.releaseAll().orDesktopFailure;

  @override
  Future<void> end() async {}

  @override
  Future<DesktopPermissions> permissions() async {
    final granted = await _api.permissions().orDesktopFailure;
    return DesktopPermissions(screen: granted.screen, input: granted.input);
  }

  @override
  Future<void> request(DesktopPermission permission) =>
      _api.request(permissionOf(permission)).orDesktopFailure;
}

/// The one native frame feed, which serves every listener: the first starts it
/// with its parameters, and the last to cancel stops it.
class _FrameFeed {
  _FrameFeed(this._api, this._callbacks);

  final CephalonHostApi _api;
  final CephalonCallbacks _callbacks;

  final _sinks = <StreamController<DesktopPicture>>[];
  StreamSubscription<DesktopPicture>? _native;
  int _epoch = 0;

  void _deliver(DesktopPicture picture) {
    for (final sink in [..._sinks]) {
      if (!sink.isClosed) sink.add(picture);
    }
  }

  /// Ends the feed [epoch] started: drops its native subscription and closes
  /// every listener, after reporting [error] where there was one.
  void _end(int epoch, {Object? error}) {
    if (epoch != _epoch) return;
    _epoch++;
    final native = _native;
    _native = null;
    unawaited(native?.cancel());
    final sinks = [..._sinks];
    _sinks.clear();
    for (final sink in sinks) {
      if (sink.isClosed) continue;
      if (error != null) sink.addError(error);
      sink.close();
    }
  }

  Stream<DesktopPicture> listen(int? display, int? maxWidth, double fps) {
    late final StreamController<DesktopPicture> out;
    out = StreamController(
      onListen: () {
        _sinks.add(out);
        if (_sinks.length != 1) return;
        final epoch = ++_epoch;
        _native = _callbacks.frames
            .map(pictureOf)
            .listen(
              _deliver,
              onError: (Object error) => _end(epoch, error: error),
              onDone: () => _end(epoch),
            );
        unawaited(
          _api
              .startFrames(display, maxWidth, fps)
              .orDesktopFailure
              .then(
                (_) {},
                onError: (Object error) => _end(epoch, error: error),
              ),
        );
      },
      onCancel: () async {
        _sinks.remove(out);
        if (_sinks.isNotEmpty) return;
        final epoch = ++_epoch;
        final native = _native;
        _native = null;
        await native?.cancel();
        // A new listener may have started a feed while this cancel awaited.
        if (epoch != _epoch || native == null) return;
        await _api.stopFrames();
      },
    );
    return out.stream;
  }
}

class ChannelGhost implements GhostCursor {
  ChannelGhost(this._api);

  final CephalonHostApi _api;

  @override
  Future<void> show() => _api.showGhost().orDesktopFailure;

  @override
  Future<void> moveTo(double x, double y, {Duration over = Duration.zero}) =>
      _api.moveGhost(x, y, over.inMilliseconds).orDesktopFailure;

  @override
  Future<void> hide() => _api.hideGhost().orDesktopFailure;
}

class ChannelCephalonWindow implements CephalonWindow {
  ChannelCephalonWindow(this._api);

  final CephalonHostApi _api;

  @override
  Future<void> enterBar({required double height}) =>
      _api.enterBar(height).orDesktopFailure;

  @override
  Future<void> leaveBar() => _api.leaveBar().orDesktopFailure;

  @override
  Future<void> focusBar() => _api.focusBar().orDesktopFailure;
}

class ChannelHotkey implements CephalonHotkey {
  ChannelHotkey(this._api, this._callbacks, {required this.fallback});

  final CephalonHostApi _api;
  final CephalonCallbacks _callbacks;

  @override
  final String fallback;

  @override
  Future<void> register(String shortcut) =>
      _api.registerHotkey(shortcut).orDesktopFailure;

  @override
  Future<void> unregister() => _api.unregisterHotkey().orDesktopFailure;

  @override
  Stream<void> get activated => _callbacks.hotkeys;
}

DesktopDisplay displayOf(CephalonDisplay display) => DesktopDisplay(
  id: display.id,
  bounds: DesktopRect(display.left, display.top, display.width, display.height),
  scale: display.scale,
  primary: display.primary,
);

DesktopPicture pictureOf(CephalonPicture picture) => DesktopPicture(
  jpeg: picture.jpeg,
  width: picture.width,
  height: picture.height,
  display: displayOf(picture.display),
  capturedAt: DateTime.fromMillisecondsSinceEpoch(picture.capturedAtMs),
);

CephalonAction actionOf(DesktopAction action) => switch (action) {
  PointerMove(:final x, :final y) => CephalonAction(
    kind: CephalonActionKind.move,
    x: x,
    y: y,
  ),
  PointerButton(:final x, :final y, :final button, :final down) =>
    CephalonAction(
      kind: CephalonActionKind.button,
      x: x,
      y: y,
      button: buttonOf(button),
      down: down,
    ),
  PointerClick(:final x, :final y, :final button, :final count) =>
    CephalonAction(
      kind: CephalonActionKind.click,
      x: x,
      y: y,
      button: buttonOf(button),
      count: count,
    ),
  PointerScroll(:final x, :final y, :final dy, :final dx) => CephalonAction(
    kind: CephalonActionKind.scroll,
    x: x,
    y: y,
    dy: dy,
    dx: dx,
  ),
  KeyPress(:final key, :final hold, :final at) => CephalonAction(
    kind: CephalonActionKind.key,
    key: key,
    hold: hold,
    x: at?.x,
    y: at?.y,
  ),
  TypeText(:final text, :final at) => CephalonAction(
    kind: CephalonActionKind.text,
    text: text,
    x: at?.x,
    y: at?.y,
  ),
};

CephalonPath pathOf(ActPath path) => switch (path) {
  ActPath.accessibility => CephalonPath.accessibility,
  ActPath.targeted => CephalonPath.targeted,
  ActPath.realPointer => CephalonPath.realPointer,
};

ActPath actPathOf(CephalonPath path) => switch (path) {
  CephalonPath.accessibility => ActPath.accessibility,
  CephalonPath.targeted => ActPath.targeted,
  CephalonPath.realPointer => ActPath.realPointer,
};

CephalonButton buttonOf(MouseButton button) => switch (button) {
  MouseButton.left => CephalonButton.left,
  MouseButton.right => CephalonButton.right,
  MouseButton.middle => CephalonButton.middle,
};

CephalonPermission permissionOf(DesktopPermission permission) =>
    switch (permission) {
      DesktopPermission.screen => CephalonPermission.screen,
      DesktopPermission.input => CephalonPermission.input,
    };
