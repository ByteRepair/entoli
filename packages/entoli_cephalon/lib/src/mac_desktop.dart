import "dart:async";
import "dart:ui" show Offset, Rect;

import "package:entoli_core/model/desktop/desktop_host.dart";
import "package:flutter/services.dart" show PlatformException;

import "cephalon_contract.g.dart";

/// macOS's desktop over the plugin: ScreenCaptureKit sees it, Core Graphics
/// events drive it, an event tap hears the user, and Carbon's hot keys
/// carry the shortcut.
class MacDesktop implements DesktopHost, CephalonWindow, NativeDesktopEvents {
  MacDesktop() {
    NativeDesktopEvents.setUp(this);
  }

  final _native = NativeDesktop();
  final _touches = StreamController<UserTouch>.broadcast();
  final _shortcut = StreamController<void>.broadcast();

  @override
  bool get available => true;

  @override
  Future<List<DesktopDisplay>> displays() async => [
    for (final display in await _native.displays())
      DesktopDisplay(id: display.id, frame: _rect(display.frame)),
  ];

  @override
  Future<DesktopPicture> capture({
    required int active,
    required int width,
  }) async {
    final picture = await _guard(() => _native.capture(active, width));
    return DesktopPicture(
      jpeg: picture.jpeg,
      width: picture.width,
      height: picture.height,
      mouseDisplay: picture.mouseDisplay,
      views: [
        for (final view in picture.views)
          DisplayView(
            display: view.display,
            pixels: _rect(view.pixels),
            frame: _rect(view.frame),
          ),
      ],
    );
  }

  @override
  Future<Offset> pointer() async {
    final at = await _native.pointer();
    return Offset(at[0], at[1]);
  }

  @override
  Future<void> glide(Offset to, Duration over) =>
      _native.glide(to.dx, to.dy, over.inMilliseconds);

  @override
  Future<void> button(DesktopButton button, {required bool down}) =>
      _native.button(NativeButton.values.byName(button.name), down);

  @override
  Future<void> scroll(int dy, int dx) => _native.scroll(dy, dx);

  @override
  Future<void> key(String chord, {required bool down}) =>
      _guard(() => _native.key(chord, down));

  @override
  Future<void> type(String text) => _native.type(text);

  /// The system's symbolic hot keys, as macOS sets them out of the box.
  @override
  Map<String, String> get hotkeys => const {
    "spotlight": "cmd+space",
    "missionControl": "ctrl+up",
    "applicationWindows": "ctrl+down",
    "spaceLeft": "ctrl+left",
    "spaceRight": "ctrl+right",
    "showDesktop": "f11",
    "appSwitcher": "cmd+tab",
    "screenshot": "cmd+shift+3",
    "screenshotArea": "cmd+shift+4",
    "screenshotOptions": "cmd+shift+5",
    "forceQuit": "cmd+alt+escape",
    "lockScreen": "ctrl+cmd+q",
  };

  @override
  Future<void> releaseAll() => _native.releaseAll();

  @override
  Future<void> showCursor(bool shown) => _native.showCursor(shown);

  @override
  Future<void> pointCursor(double degrees) => _native.pointCursor(degrees);

  @override
  Future<void> mark(List<DesktopMark> marks) => _native.mark([
    for (final mark in marks)
      NativeMark(
        kind: mark.kind.name,
        points: [
          for (final p in mark.points) ...[p.dx, p.dy],
        ],
        color: mark.color,
        fill: mark.fill,
        width: mark.width,
        radius: mark.radius,
        start: mark.angles?.$1,
        end: mark.angles?.$2,
        text: mark.text,
        size: mark.size,
        emphasized: mark.emphasized,
      ),
  ]);

  @override
  Stream<UserTouch> get touches => _touches.stream;

  @override
  Future<void> watch(bool on) => _native.watch(on);

  @override
  Future<void> confirming(bool on) => _native.confirming(on);

  @override
  Future<DesktopFocus> focus() async {
    final focus = await _native.focus();
    return DesktopFocus(
      element: focus.element,
      selectedText: focus.selectedText,
    );
  }

  @override
  Future<String?> elementAt(Offset at) => _native.elementAt(at.dx, at.dy);

  @override
  Future<DesktopPermissions> permissions() async {
    final granted = await _native.permissions();
    return DesktopPermissions(screen: granted.screen, input: granted.input);
  }

  @override
  Future<void> request(DesktopPermission permission) =>
      _native.request(NativePermission.values.byName(permission.name));

  @override
  Future<void> enterBar({required double height}) => _native.enterBar(height);

  @override
  Future<void> leaveBar() => _native.leaveBar();

  @override
  Future<void> registerShortcut(String chord) =>
      _guard(() => _native.registerShortcut(chord));

  @override
  Future<void> unregisterShortcut() => _native.unregisterShortcut();

  @override
  Stream<void> get shortcutPressed => _shortcut.stream;

  @override
  void touched(String scope, String? key) =>
      _touches.add(UserTouch(TouchScope.values.byName(scope), key: key));

  @override
  void shortcut() => _shortcut.add(null);

  static Rect _rect(NativeRect r) => Rect.fromLTWH(r.x, r.y, r.width, r.height);

  /// The platform's refusal in its words.
  static Future<T> _guard<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on PlatformException catch (e) {
      throw DesktopFailure(e.message ?? e.code);
    }
  }
}
