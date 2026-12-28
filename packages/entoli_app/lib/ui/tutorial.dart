import "dart:async";

import "package:entoli_core/model/chat_log.dart" show MessageRecord;
import "package:entoli_core/model/chat_repository.dart"
    show Appended, RepoEvent;
import "package:entoli_core/model/l10n/translation.dart" show Translations;
import "package:entoli_core/model/models.dart" show MessageRole;
import "package:entoli_core/transcript/translation.dart"
    show translationProvider;
import "package:entoli_tutorial/entoli_tutorial.dart";
import "package:flutter/widgets.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../core/l10n/translation.dart";
import "../providers.dart";
import "selection.dart";
import "tutorial_anchors.dart";

/// A message the user sent to the chat on screen. The chat log reports one as
/// an append; the guide's step waits on this.
const tutorialMessageSent = TutorialSignal("message-sent");

/// The tutorial's steps.
final tutorialStepsProvider = Provider<List<TutorialStep>>((ref) {
  final tr = ref.watch(translationProvider);
  return [
    TutorialStep(
      id: "welcome",
      title: tr.devices.welcomeToEntoli,
      anchors: const [tutorialComposerAnchor],
      content: (_) => TutorialMarkdown(tr.tutorial.welcomeBody),
    ),
    TutorialStep(
      id: "talking",
      title: tr.tutorial.talkingTitle,
      anchors: const [tutorialComposerFieldAnchor, tutorialComposerSendAnchor],
      interactive: true,
      passesOn: tutorialMessageSent,
      content: (_) => TutorialMarkdown(tr.tutorial.talkingBody),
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
  final sent = _watchSent(container);
  final TutorialOutcome? outcome;
  try {
    outcome = await showTutorial(context, steps: steps, copy: copy);
  } finally {
    await sent.cancel();
  }
  if (outcome != null) {
    await container
        .read(appSettingsProvider.notifier)
        .setTutorialFinished(true);
  }
}

/// The chat log's own appends, told to the guide as [tutorialMessageSent] while
/// one is a message the user wrote in the chat on screen.
StreamSubscription<RepoEvent> _watchSent(ProviderContainer container) =>
    container.read(chatRepositoryProvider).changes.listen((event) {
      if (event is! Appended) return;
      if (event.chatId != container.read(selectedChatIdProvider)) return;
      final wrote = event.records.any(
        (record) =>
            record is MessageRecord &&
            record.role == MessageRole.user &&
            record.sender == null,
      );
      if (wrote) TutorialSignals.fire(tutorialMessageSent);
    });
