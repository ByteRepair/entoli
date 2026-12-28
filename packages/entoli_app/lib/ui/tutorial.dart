import "dart:async";

import "package:entoli_core/model/builtin_project.dart"
    show AnonymousProject, omadaBaseProject;
import "package:entoli_core/model/chat_log.dart"
    show ChatRecord, MessageRecord, recordsOf, TurnEnd;
import "package:entoli_core/model/chat_repository.dart"
    show Appended, RepoEvent;
import "package:entoli_core/model/l10n/translation.dart" show Translations;
import "package:entoli_core/model/log.dart" show logFailure;
import "package:entoli_core/model/models.dart"
    show CompletionKind, Message, MessagePart, MessageRole;
import "package:entoli_core/model/project.dart"
    show ProjectRef, projectNameFrom;
import "package:entoli_core/transcript/translation.dart"
    show translationProvider;
import "package:entoli_core/view/widgets/dialogs.dart" show dialogConfirmAnchor;
import "package:entoli_core/view/widgets/side_panel_frame.dart"
    show SidePanelFrame, SidePanelMode;
import "package:entoli_tutorial/entoli_tutorial.dart";
import "package:flutter/widgets.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:uuid/uuid.dart";

import "../app/composer.dart" show ComposerAction;
import "../app/devices/project.dart" show completionsProvider;
import "../core/l10n/translation.dart";
import "../providers.dart";
import "anchor_ids.dart";
import "app_routes.dart" show appRoutesProvider, toConversation;
import "chat/chat_settings_page.dart" show openChatSettings;
import "chat/widgets/composer.dart" show ComposerState;
import "project_actions.dart" show openProjectSettings;
import "selection.dart";
import "settings/settings_category.dart" show SettingsCategory, openSettings;

/// A message the user sent to the chat on screen. The chat log reports one as
/// an append; the guide's step waits on this.
const tutorialMessageSent = TutorialSignal("message-sent");

/// The new-project page says what the step asked of its name and description.
const tutorialProjectDetailsTyped = TutorialSignal("project-details-typed");

/// The project the last steps make exists, with the plan chat open in it.
const tutorialProjectCreated = TutorialSignal("project-created");

/// The project made is deleted again, and the app is back on the new chat.
const tutorialProjectDeleted = TutorialSignal("project-deleted");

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
      advance: true,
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
      onShown: _openSettings,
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
      onShown: _openSettings,
      content: (_) => TutorialMarkdown(tr.tutorial.agentsSkillsBody),
    ),
    TutorialStep(
      id: "sync-menu",
      title: tr.tutorial.syncMenuTitle,
      anchors: [settingsCategoryAnchor(SettingsCategory.sync)],
      mode: TutorialStepMode.highlighted,
      onShown: _openSettings,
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
      onShown: _openSettings,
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
      onShown: _openSettings,
      content: (_) => TutorialMarkdown(tr.tutorial.imageVoiceBody),
    ),
    TutorialStep(
      id: "project-switcher",
      title: tr.tutorial.projectSwitcherTitle,
      anchors: const [projectSwitcherAnchor],
      mode: TutorialStepMode.interactive,
      awaits: projectsAreaAnchor,
      advance: true,
      onShown: _projectSwitcherShown,
      content: (_) => TutorialMarkdown(tr.tutorial.projectSwitcherBody),
    ),
    TutorialStep(
      id: "projects",
      title: tr.tutorial.projectsTitle,
      anchors: const [projectsAreaAnchor],
      mode: TutorialStepMode.highlighted,
      content: (_) => TutorialMarkdown(tr.tutorial.projectsBody),
    ),
    TutorialStep(
      id: "anon",
      title: tr.tutorial.anonTitle,
      anchors: [projectRowAnchor(AnonymousProject().dir)],
      mode: TutorialStepMode.highlighted,
      content: (_) => TutorialMarkdown(tr.tutorial.anonBody),
    ),
    TutorialStep(
      id: "my-team",
      title: tr.tutorial.myTeamTitle,
      anchors: [projectRowAnchor(omadaBaseProject)],
      mode: TutorialStepMode.highlighted,
      content: (_) => TutorialMarkdown(tr.tutorial.myTeamBody),
    ),
    TutorialStep(
      id: "new-project",
      title: tr.tutorial.newProjectTitle,
      anchors: const [newProjectAnchor],
      mode: TutorialStepMode.interactive,
      awaits: newProjectNameAnchor,
      advance: true,
      onShown: _newProjectShown,
      content: (_) => TutorialMarkdown(tr.tutorial.newProjectBody),
    ),
    TutorialStep(
      id: "project-details",
      title: tr.tutorial.projectDetailsTitle,
      anchors: const [newProjectNameAnchor, newProjectDescriptionAnchor],
      mode: TutorialStepMode.interactive,
      passesOn: tutorialProjectDetailsTyped,
      content: (_) => TutorialMarkdown(tr.tutorial.projectDetailsBody),
    ),
    TutorialStep(
      id: "omada-toggle",
      title: tr.tutorial.omadaToggleTitle,
      anchors: const [newProjectOmadaAnchor, newProjectCreateAnchor],
      mode: TutorialStepMode.highlighted,
      live: const [newProjectCreateAnchor],
      passesOn: tutorialProjectCreated,
      advance: true,
      content: (_) => TutorialMarkdown(tr.tutorial.omadaToggleBody),
    ),
    TutorialStep(
      id: "chat-title",
      title: tr.tutorial.chatSettingsTitle,
      anchors: const [chatTitleAnchor],
      mode: TutorialStepMode.interactive,
      awaits: chatWorkspaceAnchor,
      advance: true,
      onShown: _chatTitleShown,
      content: (_) => TutorialMarkdown(tr.tutorial.chatSettingsOpenBody),
    ),
    TutorialStep(
      id: "chat-settings",
      title: tr.tutorial.chatSettingsTitle,
      anchors: const [chatWorkspaceAnchor],
      mode: TutorialStepMode.highlighted,
      onShown: _chatSettingsShown,
      content: (_) => TutorialMarkdown(tr.tutorial.chatSettingsBody),
    ),
    TutorialStep(
      id: "project-workspace",
      title: tr.tutorial.projectWorkspaceTitle,
      anchors: const [projectWorkspaceAnchor],
      mode: TutorialStepMode.highlighted,
      onShown: _projectPageShown,
      content: (_) => TutorialMarkdown(tr.tutorial.projectWorkspaceBody),
    ),
    TutorialStep(
      id: "project-memories",
      title: tr.tutorial.memoriesTitle,
      anchors: const [projectMemoriesAnchor],
      mode: TutorialStepMode.highlighted,
      content: (_) => TutorialMarkdown(tr.tutorial.memoriesBody),
    ),
    TutorialStep(
      id: "project-settings-button",
      title: tr.tutorial.projectSettingsTitle,
      anchors: const [projectSettingsButtonAnchor],
      mode: TutorialStepMode.interactive,
      awaits: projectSettingsPanelAnchor,
      advance: true,
      onShown: _closeProjectSettings,
      content: (_) => TutorialMarkdown(tr.tutorial.projectSettingsOpenBody),
    ),
    TutorialStep(
      id: "project-settings-panel",
      title: tr.tutorial.projectSettingsTitle,
      anchors: const [projectSettingsPanelAnchor],
      mode: TutorialStepMode.highlighted,
      onShown: _projectSettingsShown,
      content: (_) => TutorialMarkdown(tr.tutorial.projectSettingsBody),
    ),
    TutorialStep(
      id: "delete-project",
      title: tr.tutorial.deleteProjectTitle,
      anchors: const [deleteProjectAnchor, dialogConfirmAnchor],
      mode: TutorialStepMode.interactive,
      passesOn: tutorialProjectDeleted,
      advance: true,
      content: (_) => TutorialMarkdown(tr.tutorial.deleteProjectBody),
    ),
    TutorialStep(
      id: "done",
      title: tr.tutorial.doneTitle,
      content: (_) => TutorialMarkdown(tr.tutorial.doneBody),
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
  final details = _ProjectDetailsWatch()..start();
  final project = _ProjectWatch(container);
  final TutorialOutcome? outcome;
  try {
    outcome = await showTutorial(context, steps: steps, copy: copy);
  } finally {
    project.close();
    details.stop();
    await sent.cancel();
  }
  if (outcome == null) return;
  // The last steps pick a trigger into the composer; leave it as it was.
  if (outcome == TutorialOutcome.finished) _composerOnScreen()?.clearDraft();
  // And the settings and project steps left pages open over the chat.
  await _conversationShown();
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

/// A step on the chat points at the chat, so the pages the tutorial opens over
/// it — the new-project page, the project switcher and Settings — are closed
/// over it before [then] runs. A menu a step opened is not a page: the step
/// after it points into that menu, so it stays.
void _chatShown([VoidCallback? then]) {
  _closePageOverChat();
  then?.call();
}

/// Closes the page in front if it is one the tutorial opened over the chat.
void _closePageOverChat() {
  for (final id in const [newProjectNameAnchor, newProjectAnchor]) {
    final page = TutorialAnchors.contextOf(id);
    if (page == null || !(ModalRoute.of(page)?.isCurrent ?? false)) continue;
    Navigator.of(page).pop();
    return;
  }
  final card = _settingsCard;
  if (card != null && _settingsShown) {
    Navigator.of(card).pop();
    return;
  }
  _closeDrawerOverChat();
}

/// Closes every page the tutorial left open over the chat, one at a time, as
/// back would, so a page that asks is asked.
Future<void> _conversationShown() async {
  final page =
      TutorialAnchors.contextOf(chatAnchor) ??
      TutorialAnchors.contextOf(composerAnchor) ??
      TutorialAnchors.contextOf(projectSwitcherAnchor);
  if (page == null) return;
  final routes = ProviderScope.containerOf(
    page,
    listen: false,
  ).read(appRoutesProvider);
  if (routes.depth <= 1) return;
  await toConversation(page, routes);
}

/// The project switcher sits in the sidebar, so the step brings it back out
/// where the user put it away: docked again, or the drawer opened where the
/// window is too narrow to keep it beside the chat.
void _projectSwitcherShown() {
  _chatShown();
  _revealSidebar();
}

/// The sidebar back on screen where the user put it away: docked again, or the
/// drawer opened where the window is too narrow to keep it beside the chat.
void _revealSidebar() {
  final page =
      TutorialAnchors.contextOf(chatAnchor) ??
      TutorialAnchors.contextOf(composerAnchor);
  if (page == null) return;
  final panel = SidePanelFrame.of(page);
  if (panel == null) return;
  if (panel.mode == SidePanelMode.drawer ||
      panel.mode == SidePanelMode.hidden) {
    panel.reveal();
  }
}

/// The chat's own pages — its settings and a project's — open as drawers over
/// the chat, so a step on the chat closes the one in front first.
void _closeDrawerOverChat() {
  for (final id in const [chatWorkspaceAnchor, projectSettingsPanelAnchor]) {
    final page = TutorialAnchors.contextOf(id);
    if (page == null || !(ModalRoute.of(page)?.isCurrent ?? false)) continue;
    Navigator.of(page).pop();
    return;
  }
}

/// The chat title step comes after the chat settings it opened, so a walk back
/// to it closes them and the title bar is in reach again.
void _chatTitleShown() => _closeDrawerOverChat();

/// The chat settings step points into the chat settings drawer, so a walk back
/// to it from the sidebar opens them again.
void _chatSettingsShown() {
  if (TutorialAnchors.boxOf(chatWorkspaceAnchor) != null) return;
  final page = _chatPage;
  if (page == null) return;
  final chatId = ProviderScope.containerOf(
    page,
    listen: false,
  ).read(selectedChatIdProvider);
  if (chatId == null) return;
  openChatSettings(page, chatId);
}

/// The project workspace step points at the sidebar, so it closes the chat
/// settings drawer the step before it opened, and brings the sidebar back out.
void _projectPageShown() {
  _closeDrawerOverChat();
  _revealSidebar();
}

/// The project settings step points at the sidebar's button, so a walk back to
/// it closes the project settings panel the step after it opened.
void _closeProjectSettings() {
  final panel = TutorialAnchors.contextOf(projectSettingsPanelAnchor);
  if (panel == null || !(ModalRoute.of(panel)?.isCurrent ?? false)) return;
  Navigator.of(panel).pop();
}

/// The project settings panel step points into the panel, so a walk back to it
/// opens the panel again.
void _projectSettingsShown() {
  if (TutorialAnchors.boxOf(projectSettingsPanelAnchor) != null) return;
  final page = _chatPage;
  if (page == null) return;
  final at = ProviderScope.containerOf(
    page,
    listen: false,
  ).read(selectedProjectProvider);
  if (at.project == null) return;
  openProjectSettings(page, at);
}

/// The chat page, which is where the pages the tutorial opens over it are
/// opened from.
BuildContext? get _chatPage =>
    TutorialAnchors.contextOf(chatTitleAnchor) ??
    TutorialAnchors.contextOf(chatAnchor) ??
    TutorialAnchors.contextOf(composerAnchor);

/// The new-project step points at the palette's own button, so the page the
/// next step fills in is closed when a walk back to this one finds it open.
void _newProjectShown() {
  final field = TutorialAnchors.contextOf(newProjectNameAnchor);
  if (field == null) return;
  final route = ModalRoute.of(field);
  if (route == null || !route.isCurrent) return;
  Navigator.of(field).pop();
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

/// The new-project page's name field: fires [tutorialProjectDetailsTyped] once
/// it holds a name a project can be made with — the field's own rule, so the
/// step can suggest one without asking for it.
class _ProjectDetailsWatch {
  TextEditingController? _name;
  bool _watching = false;

  void start() {
    if (_watching) return;
    _watching = true;
    TutorialAnchors.addListener(_refresh);
    _refresh();
  }

  void stop() {
    if (!_watching) return;
    _watching = false;
    TutorialAnchors.removeListener(_refresh);
    _name?.removeListener(_check);
    _name = null;
  }

  /// An anchor announces itself as it is mounted, before the frame that gives
  /// it a context, so look for the field once that frame has been laid out.
  void _refresh() {
    if (!_watching) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_watching) return;
      final found = _fieldUnder(newProjectNameAnchor);
      if (identical(found, _name)) return;
      _name?.removeListener(_check);
      _name = found?..addListener(_check);
      _check();
    });
  }

  void _check() {
    if (!_watching) return;
    final name = _name;
    if (name == null || projectNameFrom(name.text) == null) return;
    TutorialSignals.fire(tutorialProjectDetailsTyped);
  }

  /// The controller of the field under the anchor [id].
  static TextEditingController? _fieldUnder(String id) {
    final anchor = TutorialAnchors.contextOf(id);
    if (anchor is! Element) return null;
    TextEditingController? controller;
    void visit(Element element) {
      if (controller != null) return;
      if (element.widget case EditableText(controller: final own)) {
        controller = own;
        return;
      }
      element.visitChildElements(visit);
    }

    anchor.visitChildElements(visit);
    return controller;
  }
}

/// The project the project steps make and the chat left open in it: fires
/// [tutorialProjectCreated] once the project is selected and its plan chat is
/// open, and [tutorialProjectDeleted] once that project is deleted again and
/// its settings panel has closed.
class _ProjectWatch {
  _ProjectWatch(this._container) {
    _selected = _container.listen(selectedProjectProvider, _onSelected);
    TutorialAnchors.addListener(_check);
  }

  final ProviderContainer _container;
  late final ProviderSubscription<ProjectRef> _selected;

  /// The project the user just made, once it is the one selected.
  String? _made;

  /// Whether the plan chat has been opened in [_made].
  bool _opened = false;

  /// Whether [_made] has been deleted.
  bool _deleted = false;

  bool _closed = false;

  void _onSelected(ProjectRef? _, ProjectRef next) {
    if (next.device != null) return;
    if (next.project case final project?) {
      if (_made == project) return;
      _made = project;
    } else if (_made != null) {
      _deleted = true;
    }
    _check();
  }

  void _check() {
    if (_closed) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_closed) return;
      if (_made case final project? when !_opened) {
        _openPlanChat(project);
      } else if (_deleted) {
        _fireDeleted();
      }
    });
  }

  /// Once the new-project page has gone, the chat is written into the project
  /// and opened, so the step after this one points at a real conversation.
  Future<void> _openPlanChat(String project) async {
    if (TutorialAnchors.boxOf(newProjectNameAnchor) != null ||
        TutorialAnchors.boxOf(newProjectCreateAnchor) != null) {
      return;
    }
    _opened = true;
    try {
      await _PlanChat.open(_container, project);
    } catch (e) {
      logFailure("tutorial", "could not start the plan chat", e);
    }
    if (_closed) return;
    TutorialSignals.fire(tutorialProjectCreated);
  }

  void _fireDeleted() {
    if (TutorialAnchors.boxOf(projectSettingsPanelAnchor) != null) return;
    _deleted = false;
    TutorialSignals.fire(tutorialProjectDeleted);
  }

  void close() {
    _closed = true;
    _selected.close();
    TutorialAnchors.removeListener(_check);
  }
}

/// The chat the project steps leave open: a new chat in [project], titled for
/// the plan, with the prompt that asks for a document and Athena's reply
/// already in its log. No turn runs for either.
abstract final class _PlanChat {
  static Future<void> open(ProviderContainer container, String project) async {
    final repo = container.read(chatRepositoryProvider);
    final tr = container.read(translationProvider);
    final chat = await repo.createChat(
      project: project,
      title: tr.tutorial.planTitle,
    );
    final reply = Message(
      id: const Uuid().v4(),
      role: MessageRole.assistant,
      createdAt: DateTime.now(),
      parts: [MessagePart.text(text: tr.tutorial.planReply)],
    );
    await repo.append(chat.state.id, [
      ...recordsOf([
        repo.composeUserPrompt(tr.tutorial.planPrompt, project: project),
        reply,
      ]),
      ChatRecord.turnEnd(messageId: reply.id, reason: TurnEnd.done),
    ]);
    container.read(selectedChatIdProvider.notifier).select(chat.state.id);
  }
}
