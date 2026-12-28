import "dart:async";

import "package:entoli_core/model/chat_log.dart" show MessageRecord;
import "package:entoli_core/model/chat_repository.dart"
    show Appended, RepoEvent;
import "package:entoli_core/model/l10n/translation.dart" show Translations;
import "package:entoli_core/model/models.dart" show CompletionKind, MessageRole;
import "package:entoli_core/transcript/translation.dart"
    show translationProvider;
import "package:entoli_tutorial/entoli_tutorial.dart";
import "package:flutter/widgets.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../app/composer.dart" show ComposerAction;
import "../app/devices/project.dart" show completionsProvider;
import "../core/l10n/translation.dart";
import "../providers.dart";
import "anchor_ids.dart";
import "chat/widgets/composer.dart" show ComposerState;
import "selection.dart";
import "settings/settings_category.dart" show SettingsCategory, openSettings;

/// A message the user sent to the chat on screen. The chat log reports one as
/// an append; the guide's step waits on this.
const tutorialMessageSent = TutorialSignal("message-sent");

/// The tutorial's steps.
final tutorialStepsProvider = Provider<List<TutorialStep>>((ref) {
  final tr = ref.watch(translationProvider);
  final project = ref.watch(selectedProjectProvider);
  // With nothing to offer, clicking the entry opens no menu to point the next
  // step at, so the step waits on nothing.
  bool offers(CompletionKind kind) =>
      ref.read(completionsProvider((project: project, kind: kind))).isNotEmpty;

  return [
    TutorialStep(
      id: "welcome",
      title: tr.devices.welcomeToEntoli,
      anchors: const [composerAnchor],
      onShown: _chatShown,
      content: (_) => TutorialMarkdown(tr.tutorial.welcomeBody),
    ),
    TutorialStep(
      id: "talking",
      title: tr.tutorial.talkingTitle,
      anchors: const [composerFieldAnchor, composerSendAnchor],
      mode: TutorialStepMode.interactive,
      passesOn: tutorialMessageSent,
      onShown: _chatShown,
      content: (_) => TutorialMarkdown(tr.tutorial.talkingBody),
    ),
    TutorialStep(
      id: "chat",
      title: tr.tutorial.chatTitle,
      anchors: const [chatAnchor],
      mode: TutorialStepMode.highlighted,
      onShown: _chatShown,
      content: (_) => TutorialMarkdown(tr.tutorial.chatBody),
    ),
    TutorialStep(
      id: "composer-menu",
      title: tr.tutorial.composerMenuTitle,
      anchors: const [composerMenuAnchor],
      mode: TutorialStepMode.highlighted,
      onShown: () => _chatShown(_openComposerMenu),
      content: (_) => TutorialMarkdown(tr.tutorial.composerMenuBody),
    ),
    TutorialStep(
      id: "attachments",
      title: tr.tutorial.attachmentsTitle,
      anchors: [
        for (final action in const [
          ComposerAction.attachImage,
          ComposerAction.takePhoto,
          ComposerAction.attachFile,
        ])
          composerItemAnchor(action),
      ],
      mode: TutorialStepMode.highlighted,
      onShown: _chatShown,
      content: (_) => TutorialMarkdown(tr.tutorial.attachmentsBody),
    ),
    TutorialStep(
      id: "goal",
      title: tr.tutorial.goalTitle,
      anchors: [composerItemAnchor(ComposerAction.newGoal)],
      mode: TutorialStepMode.highlighted,
      onShown: _chatShown,
      content: (_) => TutorialMarkdown(tr.tutorial.goalBody),
    ),
    TutorialStep(
      id: "agents",
      title: tr.tutorial.agentsTitle,
      anchors: [composerItemAnchor(ComposerAction.insertAgent)],
      mode: TutorialStepMode.interactive,
      awaits: offers(CompletionKind.agent)
          ? completionMenuAnchor(CompletionKind.agent)
          : null,
      advance: true,
      onShown: _chatShown,
      content: (_) => TutorialMarkdown(tr.tutorial.agentsBody),
    ),
    TutorialStep(
      id: "agents-menu",
      title: tr.tutorial.agentsMenuTitle,
      anchors: [completionMenuAnchor(CompletionKind.agent)],
      mode: TutorialStepMode.highlighted,
      onShown: _chatShown,
      content: (_) => TutorialMarkdown(tr.tutorial.agentsMenuBody),
    ),
    TutorialStep(
      id: "skills",
      title: tr.tutorial.skillsTitle,
      anchors: [composerItemAnchor(ComposerAction.insertSkill)],
      mode: TutorialStepMode.interactive,
      awaits: offers(CompletionKind.skill)
          ? completionMenuAnchor(CompletionKind.skill)
          : null,
      advance: true,
      onShown: () => _chatShown(_reopenComposerMenu),
      content: (_) => TutorialMarkdown(tr.tutorial.skillsBody),
    ),
    TutorialStep(
      id: "skills-menu",
      title: tr.tutorial.skillsMenuTitle,
      anchors: [completionMenuAnchor(CompletionKind.skill)],
      mode: TutorialStepMode.highlighted,
      onShown: _chatShown,
      content: (_) => TutorialMarkdown(tr.tutorial.skillsMenuBody),
    ),
    TutorialStep(
      id: "settings",
      title: tr.tutorial.settingsTitle,
      onShown: _openSettings,
      content: (_) => TutorialMarkdown(tr.tutorial.settingsBody),
    ),
    TutorialStep(
      id: "profile",
      title: tr.tutorial.profileTitle,
      anchors: [settingsCategoryAnchor(SettingsCategory.profile)],
      mode: TutorialStepMode.highlighted,
      content: (_) => TutorialMarkdown(tr.tutorial.profileBody),
    ),
    TutorialStep(
      id: "agents-skills",
      title: tr.tutorial.agentsSkillsTitle,
      anchors: [
        settingsCategoryAnchor(SettingsCategory.agents),
        settingsCategoryAnchor(SettingsCategory.skills),
      ],
      mode: TutorialStepMode.highlighted,
      content: (_) => TutorialMarkdown(tr.tutorial.agentsSkillsBody),
    ),
    TutorialStep(
      id: "sync-menu",
      title: tr.tutorial.syncMenuTitle,
      anchors: [settingsCategoryAnchor(SettingsCategory.sync)],
      mode: TutorialStepMode.highlighted,
      content: (_) => TutorialMarkdown(tr.tutorial.syncMenuBody),
    ),
    TutorialStep(
      id: "integrations",
      title: tr.tutorial.integrationsTitle,
      anchors: [
        settingsCategoryAnchor(SettingsCategory.integrations),
        settingsCategoryAnchor(SettingsCategory.mcp),
      ],
      mode: TutorialStepMode.highlighted,
      content: (_) => TutorialMarkdown(tr.tutorial.integrationsBody),
    ),
    TutorialStep(
      id: "image-voice",
      title: tr.tutorial.imageVoiceTitle,
      anchors: [
        settingsCategoryAnchor(SettingsCategory.images),
        settingsCategoryAnchor(SettingsCategory.voice),
      ],
      mode: TutorialStepMode.highlighted,
      content: (_) => TutorialMarkdown(tr.tutorial.imageVoiceBody),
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
  if (outcome == null) return;
  // The last steps pick a trigger into the composer; leave it as it was.
  if (outcome == TutorialOutcome.finished) _composerOnScreen()?.clearDraft();
  // And the settings steps left Settings open over the chat.
  _chatShown();
  await container.read(appSettingsProvider.notifier).setTutorialFinished(true);
}

/// The composer on screen, through the field it anchors.
ComposerState? _composerOnScreen() {
  final field = TutorialAnchors.contextOf(composerFieldAnchor);
  return field?.findAncestorStateOfType<ComposerState>();
}

/// Settings' profile card, which is always in its list whatever this platform
/// offers, or null while Settings is not open.
BuildContext? get _settingsCard =>
    TutorialAnchors.contextOf(settingsCategoryAnchor(SettingsCategory.profile));

/// Whether Settings is the page in front.
bool get _settingsShown {
  final card = _settingsCard;
  return card != null && (ModalRoute.of(card)?.isCurrent ?? false);
}

/// A step on the chat points at the chat, so Settings is closed over it.
void _chatShown([VoidCallback? then]) {
  final card = _settingsCard;
  if (card != null && _settingsShown) Navigator.of(card).pop();
  then?.call();
}

/// The settings steps come next, so Settings is opened over the chat.
void _openSettings() {
  if (_settingsShown) return;
  final page =
      TutorialAnchors.contextOf(chatAnchor) ??
      TutorialAnchors.contextOf(composerAnchor);
  if (page == null) return;
  openSettings(page);
}

/// Whether the `+` menu is up, read off one of its entries.
bool get _composerMenuOpen =>
    TutorialAnchors.boxOf(composerItemAnchor(ComposerAction.attachImage)) !=
    null;

/// The composer menu step comes next, so the menu it points into is opened.
void _openComposerMenu() {
  if (_composerMenuOpen) return;
  _composerOnScreen()?.openMenu();
}

/// The skills step comes after the agents menu: the composer is emptied, which
/// closes that menu, and the `+` menu opened again with the skills entry.
void _reopenComposerMenu() {
  final composer = _composerOnScreen();
  if (composer == null) return;
  composer.clearDraft();
  if (_composerMenuOpen) return;
  composer.openMenu();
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
