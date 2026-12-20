import "dart:typed_data";

/// What sees the desktop: stills and frames. Cephalon's drivers take only
/// this much of a [DesktopHost].
abstract interface class DesktopVision {
  /// A still of [display], at most [maxWidth] pixels wide. Entoli's own
  /// windows are left out, and the ghost cursor is drawn in.
  Future<DesktopPicture> capture({int? display, int? maxWidth});

  /// Pictures of [display] at [fps], for a model that watches. Closing the
  /// subscription stops the capture.
  Stream<DesktopPicture> frames({int? display, int? maxWidth, double fps = 1});
}

/// The desktop Cephalon drives: pictures of it, input into it, and the ghost
/// cursor drawn over it. One per app, implemented per platform by
/// `entoli_cephalon`; phones and the web get one that is not [available].
///
/// **The user's pointer is never moved without asking.** [act] tries an
/// accessibility action first, then input sent to the app under the point;
/// only an action approved with [ActPath.realPointer] may take the real one.
abstract interface class DesktopHost implements DesktopVision {
  /// Whether this device can be driven at all.
  bool get available;

  Future<List<DesktopDisplay>> displays();

  /// Runs [action] by the first path [allowed] that works here, and answers
  /// which one it took. Throws [NeedsRealPointer] where only the real pointer
  /// would do and [allowed] does not hold it.
  Future<ActPath> act(
    DesktopAction action, {
    Set<ActPath> allowed = ActPath.background,
  });

  /// Whether only the real pointer would do [action], as far as can be told
  /// without doing it: the user is then asked once, for that. False where it
  /// cannot be told, and [act] throws [NeedsRealPointer] if it comes to it.
  Future<bool> onlyRealPointer(
    DesktopAction action, {
    Set<ActPath> allowed = ActPath.background,
  });

  /// The control at ([x], [y]) with its app, in the app's own words. Null
  /// where the system cannot say.
  Future<String?> describe(double x, double y);

  /// Lets go of every key and button Cephalon holds.
  Future<void> releaseAll();

  /// The session is over: anything opened for it, such as a remote desktop
  /// grant, is closed.
  Future<void> end();

  /// The cursor Cephalon draws in place of moving the user's.
  GhostCursor get ghost;

  Future<DesktopPermissions> permissions();

  /// Asks the system for what [permissions] says is missing: a prompt, or
  /// the settings pane where the user grants it.
  Future<void> request(DesktopPermission permission);
}

/// How an action reached the desktop.
enum ActPath {
  /// Through the accessibility tree, on the element under the point.
  accessibility,

  /// As input sent to the app under the point, not through the system's
  /// pointer.
  targeted,

  /// Through the system's one pointer and keyboard focus, which the user
  /// is also using.
  realPointer;

  /// What may run without the user being asked for their pointer.
  static const background = {accessibility, targeted};
}

/// The action could not be done without the user's own pointer.
final class NeedsRealPointer implements Exception {
  const NeedsRealPointer(this.action);
  final DesktopAction action;

  @override
  String toString() => "needs the real pointer: $action";
}

/// The desktop's native half refused or failed, by the [code] it gave. The
/// codes are listed in `packages/entoli_cephalon/lib/AGENTS.md`.
final class DesktopFailure implements Exception {
  const DesktopFailure(this.code, [this.message = ""]);
  final String code;
  final String message;

  @override
  String toString() => message.isEmpty ? code : message;
}

class DesktopDisplay {
  const DesktopDisplay({
    required this.id,
    required this.bounds,
    required this.scale,
    this.primary = false,
  });

  final int id;

  /// In desktop points.
  final DesktopRect bounds;

  /// Pixels per desktop point, which native hosts use to map points to
  /// capture pixels and draw in the right size.
  final double scale;
  final bool primary;
}

class DesktopRect {
  const DesktopRect(this.left, this.top, this.width, this.height);
  final double left;
  final double top;
  final double width;
  final double height;

  @override
  bool operator ==(Object other) =>
      other is DesktopRect &&
      other.left == left &&
      other.top == top &&
      other.width == width &&
      other.height == height;

  @override
  int get hashCode => Object.hash(left, top, width, height);
}

/// One picture of a display, and how its pixels map onto the desktop.
class DesktopPicture {
  const DesktopPicture({
    required this.jpeg,
    required this.width,
    required this.height,
    required this.display,
    required this.capturedAt,
  });

  final Uint8List jpeg;

  /// In picture pixels, which is what a model's coordinates are in.
  final int width;
  final int height;

  /// What was captured, in desktop points.
  final DesktopDisplay display;

  /// When the host took the picture, so a driver can tell its age.
  final DateTime capturedAt;

  /// The desktop point at picture pixel ([x], [y]).
  ({double x, double y}) toDesktop(num x, num y) {
    final bounds = display.bounds;
    return (
      x: bounds.left + x * bounds.width / width,
      y: bounds.top + y * bounds.height / height,
    );
  }

  /// The picture pixel at desktop point ([x], [y]).
  ({double x, double y}) fromDesktop(double x, double y) {
    final bounds = display.bounds;
    return (
      x: (x - bounds.left) * width / bounds.width,
      y: (y - bounds.top) * height / bounds.height,
    );
  }
}

enum MouseButton { left, right, middle }

/// One thing done to the desktop, at desktop points.
sealed class DesktopAction {
  const DesktopAction();
}

final class PointerMove extends DesktopAction {
  const PointerMove(this.x, this.y);
  final double x;
  final double y;

  @override
  String toString() => "move $x,$y";
}

final class PointerButton extends DesktopAction {
  const PointerButton(this.x, this.y, this.button, {required this.down});
  final double x;
  final double y;
  final MouseButton button;
  final bool down;

  @override
  String toString() => "${button.name} ${down ? "down" : "up"} at $x,$y";
}

final class PointerClick extends DesktopAction {
  const PointerClick(this.x, this.y, this.button, {this.count = 1});
  final double x;
  final double y;
  final MouseButton button;
  final int count;

  @override
  String toString() => "${button.name} click x$count at $x,$y";
}

final class PointerScroll extends DesktopAction {
  const PointerScroll(this.x, this.y, {required this.dy, this.dx = 0});
  final double x;
  final double y;
  final int dy;
  final int dx;

  @override
  String toString() => "scroll $dy,$dx at $x,$y";
}

/// A key by its name, such as `enter`, `a` or `cmd+c`. `cmd`/`command` is
/// Command on macOS and Control on the other desktops, so `cmd+c` copies
/// everywhere; `super`/`meta` is each desktop's own logo key.
final class KeyPress extends DesktopAction {
  const KeyPress(this.key, {this.hold = false, this.at});
  final String key;

  /// Kept down until the host's `releaseAll`, rather than let go at once.
  final bool hold;

  /// Where the ghost cursor is, which says what the key is for.
  final ({double x, double y})? at;

  @override
  String toString() => "key $key${hold ? " down" : ""}";
}

final class TypeText extends DesktopAction {
  const TypeText(this.text, {this.at});
  final String text;
  final ({double x, double y})? at;

  @override
  String toString() => "type ${text.length} characters";
}

/// The cursor Cephalon draws: white with a blue-black border, over every
/// window and left out of every capture.
abstract interface class GhostCursor {
  Future<void> show();
  Future<void> moveTo(double x, double y, {Duration over = Duration.zero});
  Future<void> hide();
}

enum DesktopPermission { screen, input }

class DesktopPermissions {
  const DesktopPermissions({required this.screen, required this.input});

  final bool screen;
  final bool input;

  bool get all => screen && input;

  bool has(DesktopPermission permission) => switch (permission) {
    DesktopPermission.screen => screen,
    DesktopPermission.input => input,
  };
}

/// The host where nothing can be driven: phones, the web, and tests that do
/// not drive.
class NoDesktop implements DesktopHost {
  const NoDesktop();

  @override
  bool get available => false;

  @override
  Future<List<DesktopDisplay>> displays() async => const [];

  @override
  Future<DesktopPicture> capture({int? display, int? maxWidth}) =>
      throw UnsupportedError("no desktop to capture");

  @override
  Stream<DesktopPicture> frames({
    int? display,
    int? maxWidth,
    double fps = 1,
  }) => const Stream.empty();

  @override
  Future<ActPath> act(
    DesktopAction action, {
    Set<ActPath> allowed = ActPath.background,
  }) => throw UnsupportedError("no desktop to drive");

  @override
  Future<bool> onlyRealPointer(
    DesktopAction action, {
    Set<ActPath> allowed = ActPath.background,
  }) async => false;

  @override
  Future<String?> describe(double x, double y) async => null;

  @override
  Future<void> releaseAll() async {}

  @override
  Future<void> end() async {}

  @override
  GhostCursor get ghost => const _NoGhost();

  @override
  Future<DesktopPermissions> permissions() async =>
      const DesktopPermissions(screen: false, input: false);

  @override
  Future<void> request(DesktopPermission permission) async {}
}

class _NoGhost implements GhostCursor {
  const _NoGhost();

  @override
  Future<void> show() async {}

  @override
  Future<void> moveTo(
    double x,
    double y, {
    Duration over = Duration.zero,
  }) async {}

  @override
  Future<void> hide() async {}
}
