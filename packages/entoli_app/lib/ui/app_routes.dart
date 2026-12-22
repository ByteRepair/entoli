import "dart:async";

import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

/// What the app's Navigator holds over the conversation, its first route;
/// installed on the Navigator from `main`.
class AppRoutes extends NavigatorObserver {
  final List<Route<Object?>> _stack = [];

  int get depth => _stack.length;

  final ValueNotifier<int> _depth = ValueNotifier(0);

  void _changed() {
    _depth.value = _stack.length;
  }

  Future<void> _downTo(int most) async {
    if (depth <= most) return;
    final answered = Completer<void>();
    void check() {
      if (depth <= most && !answered.isCompleted) answered.complete();
    }

    _depth.addListener(check);
    await answered.future;
    _depth.removeListener(check);
  }

  @override
  void didPush(Route<Object?> route, Route<Object?>? previousRoute) {
    _stack.add(route);
    _changed();
  }

  @override
  void didPop(Route<Object?> route, Route<Object?>? previousRoute) {
    _stack.remove(route);
    _changed();
  }

  @override
  void didRemove(Route<Object?> route, Route<Object?>? previousRoute) {
    _stack.remove(route);
    _changed();
  }

  @override
  void didReplace({Route<Object?>? newRoute, Route<Object?>? oldRoute}) {
    final at = oldRoute == null ? -1 : _stack.indexOf(oldRoute);
    if (newRoute != null) {
      at < 0 ? _stack.add(newRoute) : _stack[at] = newRoute;
    } else if (at >= 0) {
      _stack.removeAt(at);
    }
    _changed();
  }
}

final appRoutesProvider = Provider<AppRoutes>((ref) => AppRoutes());

/// Close the pages over the conversation one at a time, as the back key
/// would, so a page that asks is asked; if one stays, nothing else closes.
/// Asking again instead would close its question and ask again, for ever.
Future<bool> toConversation(BuildContext context, AppRoutes routes) async {
  final navigator = Navigator.of(context);
  while (routes.depth > 1) {
    final before = routes.depth;
    await navigator.maybePop();
    if (routes.depth > before) {
      await routes._downTo(before);
      // The page goes after its answer, not with it.
      await WidgetsBinding.instance.endOfFrame;
    }
    if (routes.depth >= before) return false;
  }
  return true;
}
