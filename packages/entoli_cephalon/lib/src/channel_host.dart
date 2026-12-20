import "dart:async";

import "package:entoli_core/model/cephalon/cephalon_window.dart";
import "package:entoli_core/model/cephalon/desktop_host.dart";
import "package:flutter/services.dart" show PlatformException;

import "cephalon_api.g.dart";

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
      _frames.addError(PlatformException(code: "capture", message: message));

  @override
  void hotkey() => _hotkey.add(null);
}

/// A [DesktopHost] whose every call is the native half's.
class ChannelDesktopHost implements DesktopHost {
  ChannelDesktopHost(this._api, this._callbacks) : ghost = ChannelGhost(_api);

  final CephalonHostApi _api;
  final CephalonCallbacks _callbacks;

  /// The one native frame feed serves every frame listener of this host. The
  /// first listener starts it with its parameters; the last to cancel stops
  /// it.
  final _frameSinks = <StreamController<DesktopPicture>>[];
  StreamSubscription<DesktopPicture>? _nativeFrames;
  int _frameEpoch = 0;

  void _deliverFrames(void Function(StreamController<DesktopPicture>) add) {
    for (final sink in [..._frameSinks]) {
      if (!sink.isClosed) add(sink);
    }
  }

  /// The native feed ended on its own: close every listener and let a new
  /// start begin again.
  void _finishFrames(int epoch) {
    if (epoch != _frameEpoch) return;
    _frameEpoch++;
    _nativeFrames = null;
    final sinks = [..._frameSinks];
    _frameSinks.clear();
    for (final sink in sinks) {
      if (!sink.isClosed) sink.close();
    }
  }

  /// The feed failed: tell every listener and close them, so a later start is
  /// not stuck behind stale sinks.
  void _failFrames(int epoch, Object error) {
    if (epoch != _frameEpoch) return;
    _frameEpoch++;
    _nativeFrames = null;
    final sinks = [..._frameSinks];
    _frameSinks.clear();
    for (final sink in sinks) {
      if (!sink.isClosed) {
        sink.addError(error);
        sink.close();
      }
    }
  }

  @override
  final ChannelGhost ghost;

  @override
  bool get available => true;

  @override
  Future<List<DesktopDisplay>> displays() async => [
    for (final display in await _api.displays()) displayOf(display),
  ];

  @override
  Future<DesktopPicture> capture({int? display, int? maxWidth}) async =>
      pictureOf(await _api.capture(display, maxWidth));

  @override
  Stream<DesktopPicture> frames({int? display, int? maxWidth, double fps = 1}) {
    late final StreamController<DesktopPicture> out;
    out = StreamController(
      onListen: () {
        _frameSinks.add(out);
        if (_frameSinks.length != 1) return;
        final epoch = ++_frameEpoch;
        _nativeFrames = _callbacks.frames
            .map(pictureOf)
            .listen(
              (picture) => _deliverFrames((sink) => sink.add(picture)),
              onError: (Object error) => _failFrames(epoch, error),
              onDone: () => _finishFrames(epoch),
            );
        unawaited(
          _api
              .startFrames(display, maxWidth, fps)
              .then(
                (_) {},
                onError: (Object error) => _failFrames(epoch, error),
              ),
        );
      },
      onCancel: () async {
        _frameSinks.remove(out);
        if (_frameSinks.isNotEmpty) return;
        final epoch = _frameEpoch;
        final native = _nativeFrames;
        _nativeFrames = null;
        _frameEpoch++;
        await native?.cancel();
        // A new listener may have started a feed while this cancel awaited.
        if (_frameSinks.isNotEmpty || epoch + 1 != _frameEpoch) return;
        await _api.stopFrames();
      },
    );
    return out.stream;
  }

  @override
  Future<ActPath> act(
    DesktopAction action, {
    Set<ActPath> allowed = ActPath.background,
  }) async {
    try {
      final path = await _api.act(actionOf(action), [
        for (final path in allowed) pathOf(path),
      ]);
      return actPathOf(path);
    } on PlatformException catch (e) {
      if (e.code == "needsRealPointer") throw NeedsRealPointer(action);
      rethrow;
    }
  }

  @override
  Future<void> releaseAll() => _api.releaseAll();

  @override
  Future<void> end() async {}

  @override
  Future<DesktopPermissions> permissions() async {
    final granted = await _api.permissions();
    return DesktopPermissions(screen: granted.screen, input: granted.input);
  }

  @override
  Future<void> request(DesktopPermission permission) =>
      _api.request(permissionOf(permission));
}

class ChannelGhost implements GhostCursor {
  ChannelGhost(this._api);

  final CephalonHostApi _api;

  @override
  ({double x, double y})? position;

  @override
  Future<void> show() => _api.showGhost();

  @override
  Future<void> moveTo(double x, double y, {Duration over = Duration.zero}) {
    position = (x: x, y: y);
    return _api.moveGhost(x, y, over.inMilliseconds);
  }

  @override
  Future<void> hide() {
    position = null;
    return _api.hideGhost();
  }
}

class ChannelCephalonWindow implements CephalonWindow {
  ChannelCephalonWindow(this._api);

  final CephalonHostApi _api;

  @override
  Future<void> enterBar({required double height}) => _api.enterBar(height);

  @override
  Future<void> leaveBar() => _api.leaveBar();

  @override
  Future<void> focusBar() => _api.focusBar();
}

class ChannelHotkey implements CephalonHotkey {
  ChannelHotkey(this._api, this._callbacks, {required this.fallback});

  final CephalonHostApi _api;
  final CephalonCallbacks _callbacks;

  @override
  final String fallback;

  @override
  Future<void> register(String shortcut) => _api.registerHotkey(shortcut);

  @override
  Future<void> unregister() => _api.unregisterHotkey();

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
