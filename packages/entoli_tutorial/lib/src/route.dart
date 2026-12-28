import "package:flutter/material.dart";

import "copy.dart";
import "guide.dart";
import "session.dart";
import "step.dart";

/// Runs [steps] over the app as a route the user can leave only by finishing
/// or skipping. Returns how it ended, or null where there were no steps.
///
/// The route is transparent and lays no barrier of its own: the guide draws
/// the barrier under its window, with a hole over an interactive step's
/// anchor that taps fall through.
Future<TutorialOutcome?> showTutorial(
  BuildContext context, {
  required List<TutorialStep> steps,
  TutorialCopy copy = const TutorialCopy(),
}) {
  if (steps.isEmpty) return Future.value(null);
  return Navigator.of(
    context,
    rootNavigator: true,
  ).push<TutorialOutcome>(_TutorialRoute(steps: steps, copy: copy));
}

class _TutorialRoute extends PageRouteBuilder<TutorialOutcome> {
  _TutorialRoute({
    required List<TutorialStep> steps,
    required TutorialCopy copy,
  }) : super(
         opaque: false,
         barrierDismissible: false,
         barrierColor: Colors.transparent,
         transitionDuration: const Duration(milliseconds: 180),
         reverseTransitionDuration: const Duration(milliseconds: 140),
         pageBuilder: (routeContext, animation, secondaryAnimation) =>
             TutorialGuide(
               steps: steps,
               copy: copy,
               onFinished: () =>
                   Navigator.of(routeContext).pop(TutorialOutcome.finished),
               onSkipped: () =>
                   Navigator.of(routeContext).pop(TutorialOutcome.skipped),
             ),
         transitionsBuilder: (context, animation, secondaryAnimation, child) =>
             FadeTransition(opacity: animation, child: child),
       );

  bool _active = false;

  /// The guide is the barrier: a [ModalBarrier] here would take the taps an
  /// interactive step means for the page under it.
  @override
  Widget buildModalBarrier() => const SizedBox.shrink();

  @override
  TickerFuture didPush() {
    final future = super.didPush();
    _active = true;
    TutorialSession.enter();
    return future;
  }

  @override
  bool didPop(TutorialOutcome? result) {
    _leave();
    return super.didPop(result);
  }

  @override
  void dispose() {
    _leave();
    super.dispose();
  }

  void _leave() {
    if (!_active) return;
    _active = false;
    TutorialSession.leave();
  }
}
