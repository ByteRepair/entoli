import "dart:async";
import "dart:io";
import "dart:math";

import "package:dbus/dbus.dart";
import "package:entoli_core/model/cephalon/desktop_host.dart";
import "package:entoli_core/model/keyed_queue.dart";
import "package:entoli_core/model/log.dart";

import "accessibility.dart";
import "linux_native.dart";
import "portal.dart";
import "remote_pointer.dart";

/// The Linux desktop: pictures through the Screenshot portal, clicks and
/// text through AT-SPI on X11, and the real pointer through the RemoteDesktop
/// portal. No Wayland client may send input to another, so there is no
/// [ActPath.targeted] here.
class LinuxDesktopHost implements DesktopHost {
  LinuxDesktopHost({
    required Portal portal,
    required this._native,
    required this._accessibility,
    this.settle = const Duration(milliseconds: 60),
  }) : _portal = portal,
       _pointer = RemotePointer(portal);

  final Portal _portal;
  final LinuxCapture _native;

  /// Null on Wayland: an application there does not know where its window is,
  /// and gives its controls' places from the window's own corner, so a point
  /// of the screen would find the wrong one.
  final Accessibility? _accessibility;
  final RemotePointer _pointer;

  /// How long the compositor is given to draw the desktop without the bar
  /// before the screenshot.
  final Duration settle;

  static const _screenshot = "org.freedesktop.portal.Screenshot";

  /// One picture a second at most: each is a whole screenshot, written to
  /// disk. Video would be a PipeWire stream through the ScreenCast portal.
  static const _maxFps = 1.0;

  final _hiding = KeyedQueue();

  @override
  final LinuxGhost ghost = LinuxGhost();

  @override
  bool get available => true;

  @override
  Future<List<DesktopDisplay>> displays() => _native.displays();

  /// Runs [work] after whatever else hides the bar, so that one's show
  /// cannot bring the bar back in the middle of [work].
  Future<T> _inTurn<T>(Future<T> Function() work) => _hiding.run("bar", work);

  /// Runs [work] with the bar hidden, and shows it again however [work]
  /// ends.
  Future<T> _withoutBar<T>(Future<T> Function() work) async {
    await _native.hideForCapture();
    try {
      await Future<void>.delayed(settle);
      return await work();
    } finally {
      try {
        await _native.showAfterCapture();
      } catch (e) {
        logFailure("cephalon", "could not show the bar again", e);
      }
    }
  }

  @override
  Future<DesktopPicture> capture({int? display, int? maxWidth}) async {
    try {
      return await _inTurn(() => _capture(display, maxWidth));
    } on PortalCancelled catch (e) {
      throw DesktopFailure(e.byUser ? "denied" : "capture", "$e");
    }
  }

  Future<DesktopPicture> _capture(int? id, int? maxWidth) async {
    final displays = await this.displays();
    if (displays.isEmpty) {
      throw const DesktopFailure("capture", "No monitor to capture.");
    }
    final display = id == null
        ? displays.firstWhere((d) => d.primary, orElse: () => displays.first)
        : displays.firstWhere(
            (d) => d.id == id,
            orElse: () => throw ArgumentError.value(id, "display"),
          );
    final uri = await _takeScreenshot();
    // The portal writes every screenshot to a file of its own choosing, in
    // the user's pictures on GNOME, so each is removed once read.
    final file = uri.isScheme("file") ? File.fromUri(uri) : null;
    if (file == null) {
      throw DesktopFailure("capture", "The screenshot is not a file: $uri");
    }
    try {
      final picture = await _native.encode(
        file.path,
        crop: _cropOf(display, displays),
        maxWidth: maxWidth,
        ghost: _ghostIn(display),
      );
      return DesktopPicture(
        jpeg: picture.jpeg,
        width: picture.width,
        height: picture.height,
        display: display,
        capturedAt: DateTime.now(),
      );
    } finally {
      await file.delete().catchError((_) => file);
    }
  }

  /// The portal cannot leave a window out, so the bar is hidden for the
  /// screenshot.
  Future<Uri> _takeScreenshot() => _withoutBar(() async {
    final results = await _portal.request(
      _screenshot,
      "Screenshot",
      [const DBusString("")],
      {"interactive": const DBusBoolean(false)},
    );
    final uri = results["uri"];
    if (uri == null) {
      throw const DesktopFailure("capture", "The portal named no screenshot.");
    }
    return Uri.parse(uri.asString());
  });

  /// [display]'s part of a screenshot of every monitor, which spans their
  /// bounding box.
  static Crop _cropOf(DesktopDisplay display, List<DesktopDisplay> displays) {
    final left = displays.map((d) => d.bounds.left).reduce(min);
    final top = displays.map((d) => d.bounds.top).reduce(min);
    final right = displays
        .map((d) => d.bounds.left + d.bounds.width)
        .reduce(max);
    final bottom = displays
        .map((d) => d.bounds.top + d.bounds.height)
        .reduce(max);
    final bounds = display.bounds;
    return Crop(
      (bounds.left - left) / (right - left),
      (bounds.top - top) / (bottom - top),
      bounds.width / (right - left),
      bounds.height / (bottom - top),
    );
  }

  ({double x, double y})? _ghostIn(DesktopDisplay display) {
    final at = ghost.position;
    if (at == null) return null;
    final bounds = display.bounds;
    final x = (at.x - bounds.left) / bounds.width;
    final y = (at.y - bounds.top) / bounds.height;
    return x < 0 || x > 1 || y < 0 || y > 1 ? null : (x: x, y: y);
  }

  @override
  Stream<DesktopPicture> frames({int? display, int? maxWidth, double fps = 1}) {
    final period = Duration(
      microseconds: (1e6 / (fps > 0 ? min(fps, _maxFps) : _maxFps)).round(),
    );
    var running = false;
    late final StreamController<DesktopPicture> out;
    Future<void> loop() async {
      while (running) {
        final started = DateTime.now();
        try {
          final picture = await capture(display: display, maxWidth: maxWidth);
          if (running) out.add(picture);
        } catch (e, s) {
          // A refusal would only be asked again each second.
          if (running) {
            out.addError(e, s);
            running = false;
            await out.close();
          }
          return;
        }
        final wait = period - DateTime.now().difference(started);
        if (wait > Duration.zero) await Future<void>.delayed(wait);
      }
    }

    out = StreamController(
      onListen: () {
        running = true;
        unawaited(loop());
      },
      onCancel: () => running = false,
    );
    return out.stream;
  }

  @override
  Future<ActPath> act(
    DesktopAction action, {
    Set<ActPath> allowed = ActPath.background,
  }) async {
    final real = allowed.contains(ActPath.realPointer);
    if (allowed.contains(ActPath.accessibility) &&
        await _accessibly(action, real: real)) {
      return ActPath.accessibility;
    }
    if (real) {
      // Taken before the session's dialog, so a Stop there still counts.
      final since = _pointer.generation;
      // Started before the bar hides, so the bar stays during the dialog.
      await _pointer.start(since);
      // The real pointer and keyboard go to whatever is under and in
      // focus, so the bar is hidden: it must never get the model's input.
      await _inTurn(() => _withoutBar(() => _pointer.run(action, since)));
      return ActPath.realPointer;
    }
    throw NeedsRealPointer(action);
  }

  @override
  Future<bool> onlyRealPointer(
    DesktopAction action, {
    Set<ActPath> allowed = ActPath.background,
  }) async =>
      !allowed.contains(ActPath.accessibility) ||
      !await _answered(
        () async => switch (action) {
          PointerMove() => true,
          PointerClick(
            :final x,
            :final y,
            button: MouseButton.left,
            count: 1,
          ) =>
            await _accessibility?.clickableAt(x, y) != null,
          TypeText(:final at?) =>
            await _accessibility?.editableAt(at.x, at.y) != null,
          _ => false,
        },
      );

  Future<bool> _accessibly(DesktopAction action, {required bool real}) =>
      _answered(
        () async => switch (action) {
          // Nothing moves but the ghost, which is drawn into each picture; a
          // drag on the real pointer needs the motion.
          PointerMove() => !real,
          PointerClick(
            :final x,
            :final y,
            button: MouseButton.left,
            count: 1,
          ) =>
            await _accessibility?.click(x, y) ?? false,
          TypeText(:final text, :final at?) =>
            await _accessibility?.insertText(at.x, at.y, text) ?? false,
          _ => false,
        },
      );

  /// What the accessibility tree answers, false where it does not.
  static Future<bool> _answered(Future<bool> Function() ask) async {
    try {
      return await ask();
    } on DBusMethodResponseException catch (_) {
      return false;
    } on DBusClosedException catch (_) {
      return false;
    }
  }

  @override
  Future<String?> describe(double x, double y) async {
    try {
      return await _accessibility?.describe(x, y);
    } on DBusMethodResponseException catch (_) {
      return null;
    }
  }

  @override
  Future<void> releaseAll() => _pointer.releaseAll();

  @override
  Future<void> end() => _pointer.close();

  @override
  Future<DesktopPermissions> permissions() async {
    final (screen, input) = await (
      _screenshotAvailable(),
      // The RemoteDesktop portal asks for itself, on the first action.
      _accessibility?.enabled() ?? Future.value(true),
    ).wait;
    return DesktopPermissions(screen: screen, input: input);
  }

  Future<bool> _screenshotAvailable() async {
    try {
      await _portal.object.getProperty(_screenshot, "version");
      return true;
    } catch (_) {
      return false;
    }
  }

  /// The Screenshot portal asks on the first capture; there is nothing to
  /// open before it.
  @override
  Future<void> request(DesktopPermission permission) async {
    if (permission == DesktopPermission.input) await _accessibility?.enable();
  }
}

/// The ghost cursor on Wayland, where no client may place a window over
/// the others: it is drawn into each picture, so here it is only where it
/// is.
class LinuxGhost implements GhostCursor {
  bool _shown = false;
  ({double x, double y})? _at;

  /// In desktop points, null while hidden.
  ({double x, double y})? get position => _shown ? _at : null;

  @override
  Future<void> show() async => _shown = true;

  @override
  Future<void> moveTo(
    double x,
    double y, {
    Duration over = Duration.zero,
  }) async => _at = (x: x, y: y);

  @override
  Future<void> hide() async => _shown = false;
}
