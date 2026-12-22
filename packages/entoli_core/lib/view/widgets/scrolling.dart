import "package:flutter/gestures.dart" show PointerDeviceKind;
import "package:flutter/rendering.dart" show ScrollDirection;
import "package:flutter/widgets.dart";

extension NearBottom on ScrollPosition {
  /// Whether the view is close enough to the end to count as reading the
  /// latest; how close is the caller's.
  bool nearBottom(double slack) => maxScrollExtent - pixels <= slack;
}

/// Whether a list keeps itself at the end while new content lands on it.
///
/// The answer is the user's, not the position's: a scroll gesture toward the
/// older messages detaches — however small it was, however near the end it
/// stopped — and reaching the end again by any means attaches. A gesture is
/// the only thing that detaches, which is why the open-time settles cannot.
class ScrollFollow {
  ScrollFollow(this.controller);

  final ScrollController controller;

  bool _following = true;

  /// Jumps to the end once this frame's layout has set the extent to land on;
  /// the caller fires it as new content arrives, which while a reply streams
  /// is every frame — hence the jump, and the guard rather than a position
  /// test: a scroll the user has in progress must not be jumped over.
  void jumpIfFollowing() {
    if (!_following) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_following ||
          !controller.hasClients ||
          controller.position.isScrollingNotifier.value) {
        return;
      }
      controller.jumpTo(controller.position.maxScrollExtent);
    });
  }

  /// Stop following, for a move away from the end that no gesture announces;
  /// arriving at the end attaches again.
  void detach() => _following = false;

  /// Follow again and go to the end, for the user saying something.
  void attach() {
    _following = true;
    jumpIfFollowing();
  }

  double? _viewport;

  /// What the caller's `NotificationListener` forwards: scroll notifications
  /// and metrics, of which only the viewport's size matters here — the
  /// keyboard coming up would otherwise leave the followed end under the keys.
  bool onNotification(Notification notification) {
    if (notification is ScrollMetricsNotification) {
      final viewport = notification.metrics.viewportDimension;
      if (_viewport != null && viewport != _viewport) jumpIfFollowing();
      _viewport = viewport;
      return false;
    }
    if (notification is UserScrollNotification) {
      // On a normal (non-reversed) list `forward` is the user's drag toward
      // the older messages — the gesture that says stop; what attaches is
      // arriving, not the way back down, since a fling lands where it lands.
      if (notification.direction == ScrollDirection.forward) {
        _following = false;
      }
    } else if (notification is ScrollUpdateNotification && _atEnd) {
      _following = true;
    }
    return false;
  }

  bool get _atEnd =>
      controller.hasClients && controller.position.nearBottom(0.0);
}

/// Drops focus on a touch tap or a downward swipe in [child]'s empty space, for
/// a screen with nothing to scroll, where a soft keyboard would otherwise have
/// no way down — iOS's has no key to hide it. What [child] draws keeps its own
/// taps; a mouse is left to the field's own `onTapOutside`.
class KeyboardDismissOnTouch extends StatelessWidget {
  const KeyboardDismissOnTouch({super.key, required this.child});

  final Widget child;

  static void _drop() => FocusManager.instance.primaryFocus?.unfocus();

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.translucent,
    supportedDevices: const {PointerDeviceKind.touch},
    onTap: _drop,
    onVerticalDragEnd: (d) {
      if ((d.primaryVelocity ?? 0) > 0) _drop();
    },
    child: child,
  );
}

/// Drops focus on a touch drag toward the older messages, which takes a soft
/// keyboard down with it, as a phone's own conversations do. A drag back down
/// leaves it, and so do a wheel and a trackpad, so a desktop's composer keeps
/// its caret. The drag's kind rather than the keyboard's insets, which a
/// `Scaffold` above takes out of what it hands its body.
class KeyboardDismissOnScrollBack extends StatefulWidget {
  const KeyboardDismissOnScrollBack({super.key, required this.child});

  final Widget child;

  @override
  State<KeyboardDismissOnScrollBack> createState() =>
      _KeyboardDismissOnScrollBackState();
}

class _KeyboardDismissOnScrollBackState
    extends State<KeyboardDismissOnScrollBack> {
  var _touch = false;

  bool _scrolled(ScrollNotification notification) {
    if (notification is ScrollStartNotification) {
      _touch = notification.dragDetails?.kind == PointerDeviceKind.touch;
    } else if (notification is ScrollUpdateNotification &&
        _touch &&
        notification.dragDetails != null &&
        (notification.scrollDelta ?? 0) < 0) {
      FocusManager.instance.primaryFocus?.unfocus();
    }
    return false;
  }

  @override
  Widget build(BuildContext context) =>
      NotificationListener<ScrollNotification>(
        onNotification: _scrolled,
        child: widget.child,
      );
}
