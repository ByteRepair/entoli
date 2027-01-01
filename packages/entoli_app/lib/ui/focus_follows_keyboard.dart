import "package:flutter/material.dart";

/// Whether the soft keyboard is up, published from the app's root because a
/// `Scaffold` takes the bottom inset out of what it hands down.
class KeyboardUp extends InheritedWidget {
  const KeyboardUp({super.key, required this.up, required super.child});

  final bool up;

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<KeyboardUp>()?.up ?? false;

  @override
  bool updateShouldNotify(KeyboardUp old) => up != old.up;
}

/// Drops the caret when the soft keyboard goes away, from the root of the app;
/// why the view insets are the only report of it, and why it is remembered
/// rather than looked up, is in "The keyboard and the caret" in `AGENTS.md`.
class FocusFollowsKeyboard extends StatefulWidget {
  const FocusFollowsKeyboard({super.key, required this.child});

  final Widget child;

  @override
  State<FocusFollowsKeyboard> createState() => _FocusFollowsKeyboardState();
}

class _FocusFollowsKeyboardState extends State<FocusFollowsKeyboard> {
  FocusNode? _typing;

  @override
  Widget build(BuildContext context) {
    // Reading the insets is what subscribes to them; this sits above every
    // `Scaffold`, which takes the bottom one out.
    final up = MediaQuery.viewInsetsOf(context).bottom > 0;
    if (up) {
      _typing = FocusManager.instance.primaryFocus;
    } else {
      final node = _typing;
      _typing = null;
      // Focus that moved on since, or a pushed route's scope, is not this
      // widget's to take away; unfocusing from a build lands in a microtask.
      if (node != null && node.hasFocus) node.unfocus();
    }
    return KeyboardUp(up: up, child: widget.child);
  }
}
