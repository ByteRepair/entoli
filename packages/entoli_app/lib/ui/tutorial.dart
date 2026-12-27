import "package:entoli_core/model/l10n/translation.dart" show Translations;
import "package:entoli_core/transcript/translation.dart"
    show translationProvider;
import "package:entoli_tutorial/entoli_tutorial.dart";
import "package:flutter/widgets.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../core/l10n/translation.dart";
import "../providers.dart";

/// The [TutorialAnchor] id the composer carries.
const tutorialComposerAnchor = "composer";

/// The tutorial's steps. Placeholder until the tutorial's steps are written;
/// the guide window and the anchor it points at are already in place.
final tutorialStepsProvider = Provider<List<TutorialStep>>((ref) {
  final tr = ref.watch(translationProvider);
  return [
    TutorialStep(
      id: "welcome",
      title: tr.devices.welcomeToEntoli,
      anchor: tutorialComposerAnchor,
      content: (_) => TutorialMarkdown(tr.tutorial.welcomeBody),
    ),
  ];
});

TutorialCopy tutorialCopyOf(Translations tr) => TutorialCopy(
  previous: tr.tutorial.previous,
  next: tr.common.next,
  skip: tr.tutorial.skip,
  skipTitle: tr.tutorial.skipTitle,
  skipBody: tr.tutorial.skipBody,
  skipReplay: tr.tutorial.skipReplay,
  cancel: tr.common.cancel,
  skipConfirm: tr.devices.skip,
);

/// Runs the tutorial when it has not been finished, and records that it was
/// once the user leaves it by finishing or skipping it.
Future<void> openTutorialIfNeeded(BuildContext context) async {
  if (!context.mounted) return;
  final container = ProviderScope.containerOf(context, listen: false);
  if (container.read(appSettingsProvider).tutorialFinished) return;
  final steps = container.read(tutorialStepsProvider);
  if (steps.isEmpty) return;
  final copy = tutorialCopyOf(container.read(translationProvider));
  final outcome = await showTutorial(context, steps: steps, copy: copy);
  if (outcome != null) {
    await container
        .read(appSettingsProvider.notifier)
        .setTutorialFinished(true);
  }
}
