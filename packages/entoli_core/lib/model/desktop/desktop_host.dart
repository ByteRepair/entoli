import "dart:typed_data";
import "dart:ui" show Offset, Rect;

/// The desktop Cephalon drives, as a platform gives it: what is on the
/// screens, and the system's own pointer and keyboard, driven as the user's
/// are. Points are the desktop's, in its global coordinates.
abstract interface class DesktopHost {
  /// Whether this platform can be driven at all.
  bool get available;

  Future<List<DesktopDisplay>> displays();

  /// The [active] display as the large view, [width] pixels wide, beside a
  /// thumbnail of each other display; the model's cursor drawn in, and
  /// Entoli's own windows left out.
  Future<DesktopPicture> capture({required int active, required int width});

  /// Where the pointer is.
  Future<Offset> pointer();

  /// Moves the pointer to [to] over [over], the model's cursor with it. With
  /// a button held, a drag.
  Future<void> glide(Offset to, Duration over);

  /// Presses or lets go of [button] where the pointer is. Presses close in
  /// time and place count as a double or triple click.
  Future<void> button(DesktopButton button, {required bool down});

  /// Scrolls where the pointer is, by pixels; positive [dy] is down.
  Future<void> scroll(int dy, int dx);

  /// Presses or lets go of a key with its modifiers, written as `cmd+shift+t`.
  /// Throws a [DesktopFailure] for a key it does not know.
  Future<void> key(String chord, {required bool down});

  /// Types [text] as it is, whatever the keyboard layout.
  Future<void> type(String text);

  /// The system's own shortcuts by name, such as `spotlight`, and the chord
  /// each presses.
  Map<String, String> get hotkeys;

  /// Lets go of every key and button this host holds.
  Future<void> releaseAll();

  /// Shows the model's cursor where the pointer is, or hides it.
  Future<void> showCursor(bool shown);

  /// Turns the model's cursor to point [degrees] clockwise from its usual
  /// up-left.
  Future<void> pointCursor(double degrees);

  /// Draws [marks] over the desktop for the user, in place of what was
  /// drawn before; none clears them. Pictures leave them out.
  Future<void> mark(List<DesktopMark> marks);

  /// The user's own pointer and keyboard, as they touch them, while [watch]
  /// is on. What this host posts is not among them.
  Stream<UserTouch> get touches;

  Future<void> watch(bool on);

  /// While on, Tab and Escape are the user's answer to a pending confirm:
  /// they reach [touches] and no app.
  Future<void> confirming(bool on);

  /// The element that has the keyboard, and the text selected in it.
  Future<DesktopFocus> focus();

  /// What is under [at], in a few words. Null where nothing says.
  Future<String?> elementAt(Offset at);

  Future<DesktopPermissions> permissions();

  /// Asks for [permission], or opens where the user grants it.
  Future<void> request(DesktopPermission permission);
}

class DesktopDisplay {
  const DesktopDisplay({required this.id, required this.frame});

  final int id;

  /// In desktop points.
  final Rect frame;

  @override
  bool operator ==(Object other) =>
      other is DesktopDisplay && other.id == id && other.frame == frame;

  @override
  int get hashCode => Object.hash(id, frame);
}

/// One capture: the large view of one display, the others as thumbnails.
class DesktopPicture {
  const DesktopPicture({
    required this.jpeg,
    required this.width,
    required this.height,
    required this.views,
    required this.mouseDisplay,
  });

  final Uint8List jpeg;
  final int width;
  final int height;

  /// Where each display is in the picture, the large view first, then the
  /// thumbnails in order.
  final List<DisplayView> views;

  /// The display the pointer is on.
  final int mouseDisplay;

  DisplayView get active => views.first;

  /// The view at [pixel] of the picture, null in none.
  DisplayView? viewAt(Offset pixel) =>
      views.where((view) => view.pixels.contains(pixel)).firstOrNull;

  /// The view [point] of the desktop is drawn in, the large view first.
  DisplayView? viewOf(Offset point) =>
      views.where((view) => view.frame.contains(point)).firstOrNull;
}

/// One display in a picture: where it is drawn, in picture pixels, and the
/// part of the desktop that shows.
class DisplayView {
  const DisplayView({
    required this.display,
    required this.pixels,
    required this.frame,
  });

  final int display;
  final Rect pixels;
  final Rect frame;

  Offset toDesktop(Offset pixel) => Offset(
    frame.left + (pixel.dx - pixels.left) * frame.width / pixels.width,
    frame.top + (pixel.dy - pixels.top) * frame.height / pixels.height,
  );

  Offset toPicture(Offset point) => Offset(
    pixels.left + (point.dx - frame.left) * pixels.width / frame.width,
    pixels.top + (point.dy - frame.top) * pixels.height / frame.height,
  );
}

/// Something the model drew over the desktop for the user: a shape over
/// [points], in desktop points, or text at the first.
class DesktopMark {
  const DesktopMark(
    this.kind,
    this.points, {
    this.id,
    this.color,
    this.fill,
    this.width,
    this.radius,
    this.angles,
    this.text,
    this.size,
    this.emphasized = false,
  });

  final MarkKind kind;
  final List<Offset> points;

  /// A mark drawn with the id of one already there replaces it.
  final String? id;

  /// A name, as red, or #rrggbb.
  final String? color;
  final String? fill;
  final double? width;

  /// A circle's or arc's radius, or a platter's corners'.
  final double? radius;

  /// An arc's start and end, in degrees.
  final (double, double)? angles;
  final String? text;
  final double? size;
  final bool emphasized;

  /// This mark, drawn in [view]'s picture pixels, in desktop points.
  DesktopMark placed(DisplayView view) {
    if (!points.every(view.pixels.contains)) {
      throw const DesktopFailure("marks go on the large view");
    }
    final scale = view.frame.width / view.pixels.width;
    return DesktopMark(
      kind,
      points.map(view.toDesktop).toList(),
      id: id,
      color: color,
      fill: fill,
      width: width,
      radius: radius == null ? null : radius! * scale,
      angles: angles,
      text: text,
      size: size,
      emphasized: emphasized,
    );
  }
}

/// [background] dims the whole desktop behind the other marks, its colour
/// the mark's.
enum MarkKind { rect, line, circle, arc, polyline, platter, label, background }

enum DesktopButton { left, right, middle }

/// The user touched the pointer or the keyboard. [key] names Tab or Escape
/// while confirming.
class UserTouch {
  const UserTouch(this.scope, {this.key});

  final TouchScope scope;
  final String? key;
}

enum TouchScope { pointer, keyboard }

class DesktopFocus {
  const DesktopFocus({this.element, this.selectedText});

  final String? element;
  final String? selectedText;
}

class DesktopPermissions {
  const DesktopPermissions({required this.screen, required this.input});

  /// Seeing the screen.
  final bool screen;

  /// Driving the pointer and keyboard, and hearing the user's.
  final bool input;

  bool get all => screen && input;

  bool has(DesktopPermission permission) => switch (permission) {
    DesktopPermission.screen => screen,
    DesktopPermission.input => input,
  };

  Iterable<DesktopPermission> get missing =>
      DesktopPermission.values.where((p) => !has(p));
}

enum DesktopPermission { screen, input }

/// What a platform refused, in its words.
class DesktopFailure implements Exception {
  const DesktopFailure(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Where nothing can be driven.
class UnavailableDesktopHost implements DesktopHost {
  const UnavailableDesktopHost();

  @override
  bool get available => false;

  @override
  Map<String, String> get hotkeys => const {};

  @override
  Stream<UserTouch> get touches => const Stream.empty();

  @override
  Future<DesktopPermissions> permissions() async =>
      const DesktopPermissions(screen: false, input: false);

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw const DesktopFailure("Desktop control is not available here.");
}

/// Entoli's own window as Cephalon's bar while it drives the desktop, and
/// the shortcut that starts and ends it from any app.
abstract interface class CephalonWindow {
  /// The window as a bar [height] tall: chromeless, on top on every space,
  /// out of every capture, above the Dock. What it was is put back by
  /// [leaveBar].
  Future<void> enterBar({required double height});

  Future<void> leaveBar();

  /// Throws a [DesktopFailure] where [chord] is no shortcut or is taken.
  Future<void> registerShortcut(String chord);

  Future<void> unregisterShortcut();

  Stream<void> get shortcutPressed;
}

/// Where there is no bar and no shortcut.
class NoCephalonWindow implements CephalonWindow {
  const NoCephalonWindow();

  @override
  Future<void> enterBar({required double height}) async {}

  @override
  Future<void> leaveBar() async {}

  @override
  Future<void> registerShortcut(String chord) async {}

  @override
  Future<void> unregisterShortcut() async {}

  @override
  Stream<void> get shortcutPressed => const Stream.empty();
}
