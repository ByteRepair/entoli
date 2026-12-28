import "dart:async";

import "package:flutter/widgets.dart";

import "copy.dart";
import "guide.dart";
import "step.dart";

/// Runs [steps] over the app until the user finishes or skips them. Returns how
/// it ended, or null where there were no steps.
///
/// The guide goes in the root [Overlay] rather than on a route of its own: a
/// route is pushed under every route the app opens after it, and what a step
/// points at — the composer's menu, a dialog — is one of those.
Future<TutorialOutcome?> showTutorial(
  BuildContext context, {
  required List<TutorialStep> steps,
  TutorialCopy copy = const TutorialCopy(),
}) {
  if (steps.isEmpty) return Future.value(null);
  final overlay =
      Overlay.maybeOf(context, rootOverlay: true) ??
      Navigator.of(context, rootNavigator: true).overlay;
  assert(overlay != null, "The tutorial sits in an Overlay.");
  if (overlay == null) return Future.value(null);
  final end = Completer<TutorialOutcome?>();
  late final OverlayEntry entry;
  void finish(TutorialOutcome outcome) {
    if (end.isCompleted) return;
    entry.remove();
    end.complete(outcome);
  }

  entry = OverlayEntry(
    builder: (_) => Positioned.fill(
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
        builder: (context, opacity, child) =>
            Opacity(opacity: opacity, child: child),
        child: TutorialGuide(
          steps: steps,
          copy: copy,
          onFinished: () => finish(TutorialOutcome.finished),
          onSkipped: () => finish(TutorialOutcome.skipped),
        ),
      ),
    ),
  );
  overlay.insert(entry);
  return end.future;
}
