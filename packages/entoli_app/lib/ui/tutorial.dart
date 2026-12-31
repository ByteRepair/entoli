import "dart:async";

import "package:entoli_core/model/builtin_project.dart"
    show AnonymousProject, omadaBaseProject;
import "package:entoli_core/model/chat_log.dart" show MessageRecord;
import "package:entoli_core/model/chat_repository.dart"
    show Appended, RepoEvent;
import "package:entoli_core/model/l10n/translation.dart" show Translations;
import "package:entoli_core/model/log.dart" show logFailure;
import "package:entoli_core/model/models.dart" show CompletionKind, MessageRole;
import "package:entoli_core/model/project.dart" show ProjectRef;
import "package:entoli_core/transcript/translation.dart"
    show translationProvider;
import "package:entoli_core/view/widgets/side_panel_frame.dart"
    show SidePanelFrame;
import "package:entoli_tutorial/entoli_tutorial.dart";
import "package:flutter/widgets.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../app/composer.dart" show ComposerAction;
import "../app/devices/project.dart" show projectProvider;
import "../app/first_run.dart" show openWelcomeChat, seedAnsweredChat;
import "../core/l10n/translation.dart";
import "../providers.dart";
import "anchor_ids.dart";
import "app_routes.dart" show appRoutesProvider, toConversation;
import "chat/chat_settings_page.dart" show openChatSettings;
import "chat/widgets/composer.dart" show ComposerState;
import "project_actions.dart" show openProjectSettings;
import "selection.dart";
import "settings/settings_category.dart" show SettingsCategory, openSettings;
import "sidebar/project_palette.dart" show NewProjectNamed;

/// A message the user sent to the chat on screen. The chat log reports one as
/// an append; the guide's step waits on this.
const tutorialMessageSent = TutorialSignal("message-sent");

/// The new-project page's name field holds a name a project can be made with.
const tutorialProjectDetailsTyped = TutorialSignal("project-details-typed");

/// The project the last steps make exists, with the plan chat open in it.
const tutorialProjectCreated = TutorialSignal("project-created");

/// The project made is deleted again, and the app is back on the new chat.
const tutorialProjectDeleted = TutorialSignal("project-deleted");

/// The tutorial's steps.
final tutorialStepsProvider = Provider.autoDispose<List<TutorialStep>>((ref) {
  final tr = ref.watch(translationProvider);
  final project = ref.watch(selectedProjectProvider);
  final library = ref.read(ref.read(projectProvider(project)).library);
  // With nothing to offer, clicking an entry opens no menu to point the next
  // step at, so the step waits on nothing.
  bool offers(CompletionKind kind) => library.options(kind).isNotEmpty;

  return [
    TutorialStep.markdown(
      id: "welcome",
      title: tr.devices.welcomeToEntoli,
      anchors: const [composerAnchor],
      onShown: _chatShown,
      markdown: tr.tutorial.welcomeBody,
    ),
    TutorialStep.markdown(
      id: "talking",
      chapter: "talking",
      title: tr.tutorial.talkingTitle,
      anchors: const [composerFieldAnchor, composerSendAnchor],
      mode: TutorialStepMode.interactive,
      passesOn: tutorialMessageSent,
      advance: true,
      onShown: _chatShown,
      markdown: tr.tutorial.talkingBody,
    ),
    TutorialStep.markdown(
      id: "chat",
      chapter: "talking",
      title: tr.tutorial.chatTitle,
      anchors: const [chatAnchor],
      mode: TutorialStepMode.highlighted,
      onShown: _composerShown,
      markdown: tr.tutorial.chatBody,
    ),
    TutorialStep.markdown(
      id: "composer-menu",
      chapter: "composer",
      title: tr.tutorial.composerMenuTitle,
      anchors: const [composerMenuAnchor],
      mode: TutorialStepMode.highlighted,
      onShown: (context) => _chatShown(context, _openComposerMenu),
      markdown: tr.tutorial.composerMenuBody,
    ),
    TutorialStep.markdown(
      id: "attachments",
      chapter: "composer",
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
      markdown: tr.tutorial.attachmentsBody,
    ),
    TutorialStep.markdown(
      id: "goal",
      chapter: "composer",
      title: tr.tutorial.goalTitle,
      anchors: [composerItemAnchor(ComposerAction.newGoal)],
      mode: TutorialStepMode.highlighted,
      onShown: _chatShown,
      markdown: tr.tutorial.goalBody,
    ),
    TutorialStep.markdown(
      id: "agents",
      chapter: "agents-skills",
      title: tr.tutorial.agentsTitle,
      anchors: [composerItemAnchor(ComposerAction.insertAgent)],
      mode: TutorialStepMode.interactive,
      awaits: offers(CompletionKind.agent)
          ? completionMenuAnchor(CompletionKind.agent)
          : null,
      advance: true,
      onShown: _agentsShown,
      markdown: tr.tutorial.agentsBody,
    ),
    TutorialStep.markdown(
      id: "agents-menu",
      chapter: "agents-skills",
      title: tr.tutorial.agentsMenuTitle,
      anchors: [completionMenuAnchor(CompletionKind.agent)],
      mode: TutorialStepMode.highlighted,
      onShown: _chatShown,
      markdown: tr.tutorial.agentsMenuBody,
    ),
    TutorialStep.markdown(
      id: "skills",
      chapter: "agents-skills",
      title: tr.tutorial.skillsTitle,
      anchors: [composerItemAnchor(ComposerAction.insertSkill)],
      mode: TutorialStepMode.interactive,
      awaits: offers(CompletionKind.skill)
          ? completionMenuAnchor(CompletionKind.skill)
          : null,
      advance: true,
      onShown: (context) => _chatShown(context, _reopenComposerMenu),
      markdown: tr.tutorial.skillsBody,
    ),
    TutorialStep.markdown(
      id: "skills-menu",
      chapter: "agents-skills",
      title: tr.tutorial.skillsMenuTitle,
      anchors: [completionMenuAnchor(CompletionKind.skill)],
      mode: TutorialStepMode.highlighted,
      onShown: _chatShown,
      markdown: tr.tutorial.skillsMenuBody,
    ),
    TutorialStep.markdown(
      id: "settings",
      chapter: "settings",
      title: tr.tutorial.settingsTitle,
      onShown: _settingsStepShown,
      markdown: tr.tutorial.settingsBody,
    ),
    TutorialStep.markdown(
      id: "profile",
      chapter: "settings",
      title: tr.tutorial.profileTitle,
      anchors: [settingsCategoryAnchor(SettingsCategory.profile)],
      mode: TutorialStepMode.highlighted,
      onShown: _openSettings,
      markdown: tr.tutorial.profileBody,
    ),
    TutorialStep.markdown(
      id: "agents-skills",
      chapter: "settings",
      title: tr.tutorial.agentsSkillsTitle,
      anchors: [
        settingsCategoryAnchor(SettingsCategory.agents),
        settingsCategoryAnchor(SettingsCategory.skills),
      ],
      mode: TutorialStepMode.highlighted,
      onShown: _openSettings,
      markdown: tr.tutorial.agentsSkillsBody,
    ),
    TutorialStep.markdown(
      id: "sync-menu",
      chapter: "settings",
      title: tr.tutorial.syncMenuTitle,
      anchors: [settingsCategoryAnchor(SettingsCategory.sync)],
      mode: TutorialStepMode.highlighted,
      onShown: _openSettings,
      markdown: tr.tutorial.syncMenuBody,
    ),
    TutorialStep.markdown(
      id: "integrations",
      chapter: "settings",
      title: tr.tutorial.integrationsTitle,
      anchors: [
        settingsCategoryAnchor(SettingsCategory.integrations),
        settingsCategoryAnchor(SettingsCategory.mcp),
      ],
      mode: TutorialStepMode.highlighted,
      onShown: _openSettings,
      markdown: tr.tutorial.integrationsBody,
    ),
    TutorialStep.markdown(
      id: "image-voice",
      chapter: "settings",
      title: tr.tutorial.imageVoiceTitle,
      anchors: [
        settingsCategoryAnchor(SettingsCategory.images),
        settingsCategoryAnchor(SettingsCategory.voice),
      ],
      mode: TutorialStepMode.highlighted,
      onShown: _openSettings,
      markdown: tr.tutorial.imageVoiceBody,
    ),
    TutorialStep.markdown(
      id: "project-switcher",
      chapter: "projects",
      title: tr.tutorial.projectSwitcherTitle,
      anchors: const [projectSwitcherAnchor],
      mode: TutorialStepMode.interactive,
      awaits: projectsAreaAnchor,
      advance: true,
      onShown: _projectSwitcherShown,
      markdown: tr.tutorial.projectSwitcherBody,
    ),
    TutorialStep.markdown(
      id: "projects",
      chapter: "projects",
      title: tr.tutorial.projectsTitle,
      anchors: const [projectsAreaAnchor],
      mode: TutorialStepMode.highlighted,
      markdown: tr.tutorial.projectsBody,
    ),
    TutorialStep.markdown(
      id: "anon",
      chapter: "projects",
      title: tr.tutorial.anonTitle,
      anchors: [projectRowAnchor(AnonymousProject().dir)],
      mode: TutorialStepMode.highlighted,
      markdown: tr.tutorial.anonBody,
    ),
    TutorialStep.markdown(
      id: "my-team",
      chapter: "projects",
      title: tr.tutorial.myTeamTitle,
      anchors: [projectRowAnchor(omadaBaseProject)],
      mode: TutorialStepMode.highlighted,
      markdown: tr.tutorial.myTeamBody,
    ),
    TutorialStep.markdown(
      id: "new-project",
      chapter: "new-project",
      title: tr.tutorial.newProjectTitle,
      anchors: const [newProjectAnchor],
      mode: TutorialStepMode.interactive,
      awaits: newProjectNameAnchor,
      advance: true,
      onShown: (_) => _newProjectShown(),
      markdown: tr.tutorial.newProjectBody,
    ),
    TutorialStep.markdown(
      id: "project-details",
      chapter: "new-project",
      title: tr.tutorial.projectDetailsTitle,
      anchors: const [newProjectNameAnchor, newProjectDescriptionAnchor],
      mode: TutorialStepMode.interactive,
      passesOn: tutorialProjectDetailsTyped,
      markdown: tr.tutorial.projectDetailsBody,
    ),
    TutorialStep.markdown(
      id: "omada-toggle",
      chapter: "new-project",
      title: tr.tutorial.omadaToggleTitle,
      anchors: const [newProjectOmadaAnchor, newProjectCreateAnchor],
      mode: TutorialStepMode.highlighted,
      live: const [newProjectCreateAnchor],
      passesOn: tutorialProjectCreated,
      advance: true,
      markdown: tr.tutorial.omadaToggleBody,
    ),
    TutorialStep.markdown(
      id: "chat-title",
      chapter: "plan-chat",
      title: tr.tutorial.chatSettingsTitle,
      anchors: const [chatTitleAnchor],
      mode: TutorialStepMode.interactive,
      awaits: chatWorkspaceAnchor,
      advance: true,
      onShown: (_) => _closeDrawerOverChat(),
      markdown: tr.tutorial.chatSettingsOpenBody,
    ),
    TutorialStep.markdown(
      id: "chat-settings",
      chapter: "plan-chat",
      title: tr.tutorial.chatSettingsTitle,
      anchors: const [chatWorkspaceAnchor],
      mode: TutorialStepMode.highlighted,
      onShown: _chatSettingsShown,
      markdown: tr.tutorial.chatSettingsBody,
    ),
    TutorialStep.markdown(
      id: "project-workspace",
      chapter: "plan-chat",
      title: tr.tutorial.projectWorkspaceTitle,
      anchors: const [projectWorkspaceAnchor],
      mode: TutorialStepMode.highlighted,
      onShown: _projectPageShown,
      markdown: tr.tutorial.projectWorkspaceBody,
    ),
    TutorialStep.markdown(
      id: "project-memories",
      chapter: "plan-chat",
      title: tr.tutorial.memoriesTitle,
      anchors: const [projectMemoriesAnchor],
      mode: TutorialStepMode.highlighted,
      markdown: tr.tutorial.memoriesBody,
    ),
    TutorialStep.markdown(
      id: "project-settings-button",
      chapter: "project-settings",
      title: tr.tutorial.projectSettingsTitle,
      anchors: const [projectSettingsButtonAnchor],
      mode: TutorialStepMode.interactive,
      awaits: projectSettingsPanelAnchor,
      advance: true,
      onShown: (_) => _closeProjectSettings(),
      markdown: tr.tutorial.projectSettingsOpenBody,
    ),
    TutorialStep.markdown(
      id: "project-settings-panel",
      chapter: "project-settings",
      title: tr.tutorial.projectSettingsTitle,
      anchors: const [projectSettingsPanelAnchor],
      mode: TutorialStepMode.highlighted,
      onShown: _projectSettingsShown,
      markdown: tr.tutorial.projectSettingsBody,
    ),
    TutorialStep.markdown(
      id: "delete-project",
      chapter: "project-settings",
      title: tr.tutorial.deleteProjectTitle,
      anchors: const [deleteProjectAnchor, dialogConfirmAnchor],
      mode: TutorialStepMode.interactive,
      passesOn: tutorialProjectDeleted,
      advance: true,
      markdown: tr.tutorial.deleteProjectBody,
    ),
    TutorialStep.markdown(
      id: "done",
      title: tr.tutorial.doneTitle,
      markdown: tr.tutorial.doneBody,
    ),
  ];
});

TutorialCopy tutorialCopyOf(Translations tr) => TutorialCopy(
  previous: tr.tutorial.previous,
  next: tr.common.next,
  finish: tr.tutorial.finish,
  skip: tr.tutorial.skip,
  skipTitle: tr.tutorial.skipTitle,
  skipBody: tr.tutorial.skipBody,
  skipReplay: tr.tutorial.skipReplay,
  cancel: tr.common.cancel,
  skipConfirm: tr.devices.skip,
  progress: (chapter, chapters) =>
      tr.tutorial.progress(chapter: chapter, chapters: chapters),
);

/// Runs the tutorial when it has not been finished, and records that it was
/// once the user leaves it by finishing or skipping it. Finishing it opens the
/// welcome chat the tour left behind, so the hand-off ends where it began.
/// [force] runs it regardless, for a replay of the welcome tour.
Future<void> openTutorialIfNeeded(
  BuildContext context, {
  bool force = false,
}) async {
  if (!context.mounted) return;
  final container = ProviderScope.containerOf(context, listen: false);
  if (!force && container.read(appSettingsProvider).tutorialFinished) return;
  final steps = container.read(tutorialStepsProvider);
  if (steps.isEmpty) return;
  final copy = tutorialCopyOf(container.read(translationProvider));
  final sent = _watchSent(container);
  final details = _ProjectDetailsWatch();
  final project = _ProjectWatch(container);
  final TutorialOutcome? outcome;
  try {
    outcome = await showTutorial(context, steps: steps, copy: copy);
  } finally {
    project.close();
    details.close();
    await sent.cancel();
  }
  if (outcome == null) return;
  try {
    // And the settings and project steps left pages open over the chat.
    if (context.mounted) await _conversationShown(context);
    if (outcome == TutorialOutcome.finished) await openWelcomeChat(container);
    await container
        .read(appSettingsProvider.notifier)
        .setTutorialFinished(true);
  } catch (e) {
    logFailure("tutorial", "could not finish the tutorial", e);
  }
}

/// The composer on screen, through the field it anchors.
ComposerState? _composerOnScreen() {
  final field = Anchors.contextOf(composerFieldAnchor);
  return field?.findAncestorStateOfType<ComposerState>();
}

/// Settings' profile card, which is always in its list whatever this platform
/// offers, or null while Settings is not open.
BuildContext? get _settingsCard =>
    Anchors.contextOf(settingsCategoryAnchor(SettingsCategory.profile));

/// Whether Settings is the page in front.
bool get _settingsShown {
  final card = _settingsCard;
  return card != null && (ModalRoute.of(card)?.isCurrent ?? false);
}

/// A step on the chat points at the chat, so the pages the tutorial opens over
/// it — the new-project page, the project switcher and Settings — are closed
/// over it before [then] runs. A menu a step opened is not a page: the step
/// after it points into that menu, so it stays.
void _chatShown(BuildContext _, [VoidCallback? then]) {
  _closePageOverChat();
  then?.call();
}

/// Closes the page in front if it is one the tutorial opened over the chat.
/// Only the route in front can match, so the drawers are asked after it.
void _closePageOverChat() {
  if (_popCurrent([
    newProjectNameAnchor,
    newProjectAnchor,
    settingsCategoryAnchor(SettingsCategory.profile),
  ])) {
    return;
  }
  _closeDrawerOverChat();
}

/// The chat's own pages — its settings and a project's — open as drawers over
/// the chat, so a step on the chat closes the one in front first.
void _closeDrawerOverChat() =>
    _popCurrent(const [chatWorkspaceAnchor, projectSettingsPanelAnchor]);

/// The project settings step points at the sidebar's button, so a walk back to
/// it closes the project settings panel the step after it opened.
void _closeProjectSettings() => _popCurrent(const [projectSettingsPanelAnchor]);

/// Pops the page in front if it carries one of [ids], and says whether it did.
bool _popCurrent(List<String> ids) {
  for (final id in ids) {
    final page = Anchors.contextOf(id);
    if (page == null || !(ModalRoute.of(page)?.isCurrent ?? false)) continue;
    Navigator.of(page).pop();
    return true;
  }
  return false;
}

/// Closes every page the tutorial left open over the chat, one at a time, as
/// back would, so a page that asks is asked.
Future<void> _conversationShown(BuildContext page) async {
  final routes = ProviderScope.containerOf(
    page,
    listen: false,
  ).read(appRoutesProvider);
  if (routes.depth <= 1) return;
  await toConversation(page, routes);
}

/// The chat step comes after the talking step, so the `+` menu the step after
/// it opens is put away where the user walks back to it.
void _composerShown(BuildContext context) =>
    _chatShown(context, () => _popCurrent(const [composerMenuAnchor]));

/// The agents step comes after the goal entry and before the agents menu, so a
/// walk back to it from that menu has the `+` menu reopened with the agents
/// entry, the pick the menu inserted cleared away first.
void _agentsShown(BuildContext context) => _chatShown(context, () {
  if (_composerMenuOpen) return;
  _reopenComposerMenu();
});

/// The project switcher sits in the sidebar, so the step brings it back out
/// where the user put it away: docked again, or the drawer opened where the
/// window is too narrow to keep it beside the chat.
void _projectSwitcherShown(BuildContext context) =>
    _chatShown(context, _revealSidebar);

/// The sidebar back on screen where the user put it away: docked again, or the
/// drawer opened where the window is too narrow to keep it beside the chat.
/// The panel is below the guide's context, so this is the one thing that has to
/// be asked from a widget inside the shell.
void _revealSidebar() {
  final page = _frameContext;
  if (page != null) SidePanelFrame.of(page)?.reveal();
}

/// The chat settings step points into the chat settings drawer, so a walk back
/// to it from the sidebar opens them again.
void _chatSettingsShown(BuildContext context) {
  if (Anchors.boxOf(chatWorkspaceAnchor) != null) return;
  final chatId = ProviderScope.containerOf(
    context,
    listen: false,
  ).read(selectedChatIdProvider);
  if (chatId == null) return;
  openChatSettings(context, chatId);
}

/// The project workspace step points at the sidebar, so it closes the chat
/// settings drawer the step before it opened, and brings the sidebar back out.
void _projectPageShown(BuildContext _) {
  _closeDrawerOverChat();
  _revealSidebar();
}

/// The project settings panel step points into the panel, so a walk back to it
/// opens the panel again.
void _projectSettingsShown(BuildContext context) {
  if (Anchors.boxOf(projectSettingsPanelAnchor) != null) return;
  final at = ProviderScope.containerOf(
    context,
    listen: false,
  ).read(selectedProjectProvider);
  if (at.project == null) return;
  openProjectSettings(context, at);
}

/// A context inside the app shell, for the sidebar's frame: the guide's own
/// context sits above it, in the root overlay.
BuildContext? get _frameContext =>
    Anchors.contextOf(chatTitleAnchor) ??
    Anchors.contextOf(chatAnchor) ??
    Anchors.contextOf(composerAnchor) ??
    Anchors.contextOf(projectSwitcherAnchor);

/// The new-project step points at the palette's own button, so the page the
/// next step fills in is closed when a walk back to this one finds it open.
void _newProjectShown() => _popCurrent(const [newProjectNameAnchor]);

/// The settings step comes after the composer's: the trigger the pick left in
/// the composer is cleared, which closes its menu, and Settings is opened over
/// the chat. A walk back to it from a category leaves Settings in front.
void _settingsStepShown(BuildContext context) {
  _composerOnScreen()?.clearDraft();
  _openSettings(context);
}

/// The settings steps come next, so Settings is opened over the chat.
void _openSettings(BuildContext context) {
  if (_settingsShown) return;
  openSettings(context);
}

/// Whether the `+` menu is up: its entries are on screen and their route is
/// the one in front. A menu on its way out keeps its entries built through the
/// closing animation, so the anchor alone would call it up.
bool get _composerMenuOpen {
  final entry = Anchors.contextOf(
    composerItemAnchor(ComposerAction.attachImage),
  );
  return entry != null && (ModalRoute.of(entry)?.isCurrent ?? false);
}

/// The composer menu step comes next, so the menu it points into is opened.
void _openComposerMenu() {
  if (_composerMenuOpen) return;
  _composerOnScreen()?.openMenu();
}

/// The skills step comes after the agents menu: the composer is emptied, which
/// closes that menu, and the `+` menu opened again with the skills entry. The
/// menu Agents was picked from may still be closing, so open one rather than
/// take its entries for a menu that is up.
void _reopenComposerMenu() {
  final composer = _composerOnScreen();
  if (composer == null) return;
  composer.clearDraft();
  composer.openMenu();
}

/// The chat log's own appends, told to the guide as [tutorialMessageSent] once
/// while one is a message the user wrote in the chat on screen.
StreamSubscription<RepoEvent> _watchSent(ProviderContainer container) {
  late final StreamSubscription<RepoEvent> subscription;
  subscription = container.read(chatRepositoryProvider).changes.listen((event) {
    if (event is! Appended) return;
    if (event.chatId != container.read(selectedChatIdProvider)) return;
    final wrote = event.records.any(
      (record) =>
          record is MessageRecord &&
          record.role == MessageRole.user &&
          record.sender == null,
    );
    if (!wrote) return;
    TutorialSignals.fire(tutorialMessageSent);
    subscription.cancel();
  });
  return subscription;
}

/// The new-project page's name: fires [tutorialProjectDetailsTyped] once the
/// page says the name is one a project can be made with.
class _ProjectDetailsWatch {
  _ProjectDetailsWatch() {
    Anchors.addListener(_refresh);
    _refresh();
  }

  ValueNotifier<bool>? _named;
  BuildContext? _anchor;
  bool _pending = false;
  bool _closed = false;

  /// An anchor announces itself as it is mounted, before the frame that gives
  /// it a context, so look for the page once that frame has been laid out.
  void _refresh() {
    if (_closed || _pending) return;
    _pending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pending = false;
      if (_closed) return;
      final anchor = Anchors.contextOf(newProjectNameAnchor);
      if (anchor == null || identical(anchor, _anchor)) return;
      _anchor = anchor;
      _named?.removeListener(_check);
      _named = anchor.getInheritedWidgetOfExactType<NewProjectNamed>()?.notifier
        ?..addListener(_check);
      _check();
    });
  }

  void _check() {
    if (_closed || !(_named?.value ?? false)) return;
    TutorialSignals.fire(tutorialProjectDetailsTyped);
  }

  void close() {
    _closed = true;
    Anchors.removeListener(_refresh);
    _named?.removeListener(_check);
    _named = null;
  }
}

/// The project the project steps make and the chat left open in it: fires
/// [tutorialProjectCreated] once the project is selected and its plan chat is
/// open, and [tutorialProjectDeleted] once that project is deleted again and
/// its settings panel has closed.
class _ProjectWatch {
  _ProjectWatch(this._container) {
    _selected = _container.listen(selectedProjectProvider, _onSelected);
    Anchors.addListener(_check);
  }

  final ProviderContainer _container;
  late final ProviderSubscription<ProjectRef> _selected;

  /// The project the user just made, once it is the one selected.
  String? _made;

  /// Whether the plan chat has been opened in [_made].
  bool _opened = false;

  /// Whether [_made] has been deleted.
  bool _deleted = false;

  /// Whether the new-project page has been on screen. Only a project chosen
  /// after it opens is the one made in it: a project selected from anywhere
  /// else — a link, an intent — is not the tutorial's to write a chat into.
  bool _seenPage = false;

  bool _pending = false;

  bool _closed = false;

  /// Whether the new-project page is up.
  bool get _pageOpen =>
      Anchors.contextOf(newProjectNameAnchor) != null ||
      Anchors.contextOf(newProjectCreateAnchor) != null;

  void _onSelected(ProjectRef? _, ProjectRef next) {
    if (next.device != null || !_seenPage) return;
    if (next.project case final project?) {
      if (_made == project) return;
      _made = project;
    } else if (_made != null) {
      _deleted = true;
    }
    _check();
  }

  void _check() {
    if (_closed || _pending) return;
    _pending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pending = false;
      if (_closed) return;
      if (_pageOpen) {
        _seenPage = true;
      } else if (_made case final project? when !_opened) {
        _openPlanChat(project);
      } else if (_deleted) {
        _fireDeleted();
      }
    });
  }

  /// Once the new-project page has gone, the chat is written into the project
  /// and opened, so the step after this one points at a real conversation.
  Future<void> _openPlanChat(String project) async {
    if (_pageOpen) return;
    _opened = true;
    final String chatId;
    try {
      chatId = await _seedPlanChat(_container, project);
    } catch (e) {
      logFailure("tutorial", "could not start the plan chat", e);
      return;
    }
    if (_closed) return;
    _container.read(selectedChatIdProvider.notifier).select(chatId);
    TutorialSignals.fire(tutorialProjectCreated);
  }

  void _fireDeleted() {
    if (Anchors.boxOf(projectSettingsPanelAnchor) != null) return;
    _deleted = false;
    TutorialSignals.fire(tutorialProjectDeleted);
  }

  void close() {
    _closed = true;
    _selected.close();
    Anchors.removeListener(_check);
  }
}

/// Writes the plan chat into [project]: a new chat titled for the plan, with
/// the prompt that asks for a document and Athena's reply already in its log.
/// No turn runs for either. Returns its id.
Future<String> _seedPlanChat(ProviderContainer container, String project) {
  final tr = container.read(translationProvider);
  return seedAnsweredChat(
    container,
    project: project,
    title: tr.tutorial.planTitle,
    prompt: tr.tutorial.planPrompt,
    reply: tr.tutorial.planReply,
  );
}
