import "dart:async";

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
import "chat/widgets/composer.dart" show ComposerState;
import "selection.dart";
import "settings/settings_category.dart" show SettingsCategory, openSettings;

/// A message the user sent to the chat on screen. The chat log reports one as
/// an append; the guide's step waits on this.
const tutorialMessageSent = TutorialSignal("message-sent");

/// The composer's `/` or `@` menu is up: the user picked Agents or Skills.
const tutorialCompletionMenuShown = TutorialSignal("completion-menu-shown");

/// The project the last steps make exists, with the plan chat open in it.
const tutorialProjectCreated = TutorialSignal("project-created");

/// The project made is deleted again, and the app is back on the new chat.
const tutorialProjectDeleted = TutorialSignal("project-deleted");

/// The tutorial's steps.
final tutorialStepsProvider = Provider.autoDispose<List<TutorialStep>>((ref) {
  final tr = ref.watch(translationProvider);
  final project = ref.watch(selectedProjectProvider);
  final library = ref.read(ref.read(projectProvider(project)).library);
  // With nothing to offer, clicking an entry opens no menu, so the step the
  // click should pass waits on nothing.
  bool offers(CompletionKind kind) => library.options(kind).isNotEmpty;
  final offersMenus =
      offers(CompletionKind.agent) || offers(CompletionKind.skill);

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
      title: tr.tutorial.talkingTitle,
      anchors: const [composerFieldAnchor, composerSendAnchor],
      mode: TutorialStepMode.interactive,
      passesOn: tutorialMessageSent,
      advance: true,
      onShown: _composerShown,
      markdown: tr.tutorial.talkingBody,
    ),
    TutorialStep.markdown(
      id: "composer",
      title: tr.tutorial.composerTitle,
      anchors: const [composerMenuAnchor],
      mode: TutorialStepMode.highlighted,
      onShown: (context) => _chatShown(context, _openComposerMenu),
      markdown: tr.tutorial.composerBody,
    ),
    TutorialStep.markdown(
      id: "agents-skills",
      title: tr.tutorial.agentsSkillsTitle,
      anchors: [
        composerMenuAnchor,
        composerItemAnchor(ComposerAction.insertAgent),
        composerItemAnchor(ComposerAction.insertSkill),
      ],
      mode: TutorialStepMode.highlighted,
      live: [
        composerItemAnchor(ComposerAction.insertAgent),
        composerItemAnchor(ComposerAction.insertSkill),
      ],
      passesOn: offersMenus ? tutorialCompletionMenuShown : null,
      advance: true,
      onShown: (context) => _chatShown(context, _openComposerMenu),
      markdown: tr.tutorial.agentsSkillsBody,
    ),
    TutorialStep.markdown(
      id: "settings",
      title: tr.tutorial.settingsTitle,
      anchors: const [settingsCategoriesAnchor],
      mode: TutorialStepMode.highlighted,
      onShown: _settingsStepShown,
      markdown: tr.tutorial.settingsBody,
    ),
    TutorialStep.markdown(
      id: "projects",
      title: tr.tutorial.projectsTitle,
      anchors: const [projectSwitcherAnchor, projectsAreaAnchor],
      mode: TutorialStepMode.highlighted,
      live: const [projectSwitcherAnchor],
      awaits: projectsAreaAnchor,
      onShown: _projectSwitcherShown,
      markdown: tr.tutorial.projectsBody,
    ),
    TutorialStep.markdown(
      id: "new-project",
      title: tr.tutorial.newProjectTitle,
      anchors: const [
        newProjectAnchor,
        newProjectNameAnchor,
        newProjectDescriptionAnchor,
        newProjectOmadaAnchor,
        newProjectCreateAnchor,
      ],
      mode: TutorialStepMode.highlighted,
      live: const [
        newProjectAnchor,
        newProjectNameAnchor,
        newProjectDescriptionAnchor,
        newProjectCreateAnchor,
      ],
      passesOn: tutorialProjectCreated,
      advance: true,
      onShown: (_) => _newProjectShown(),
      markdown: tr.tutorial.newProjectBody,
    ),
    TutorialStep.markdown(
      id: "plan-chat",
      title: tr.tutorial.planChatTitle,
      anchors: const [
        chatTitleAnchor,
        chatWorkspaceAnchor,
        projectWorkspaceAnchor,
        projectMemoriesAnchor,
      ],
      mode: TutorialStepMode.highlighted,
      live: const [chatTitleAnchor],
      awaits: chatWorkspaceAnchor,
      onShown: _projectPageShown,
      markdown: tr.tutorial.planChatBody,
    ),
    TutorialStep.markdown(
      id: "project-settings",
      title: tr.tutorial.projectSettingsTitle,
      anchors: const [
        projectSettingsButtonAnchor,
        projectSettingsPanelAnchor,
        deleteProjectAnchor,
        dialogConfirmAnchor,
      ],
      mode: TutorialStepMode.highlighted,
      live: const [
        projectSettingsButtonAnchor,
        deleteProjectAnchor,
        dialogConfirmAnchor,
      ],
      passesOn: tutorialProjectDeleted,
      advance: true,
      onShown: _projectPageShown,
      markdown: tr.tutorial.projectSettingsBody,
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
  final menus = _CompletionMenuWatch();
  final project = _ProjectWatch(container);
  final TutorialOutcome? outcome;
  try {
    outcome = await showTutorial(context, steps: steps, copy: copy);
  } finally {
    project.close();
    menus.close();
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

/// The composer's own step takes the cursor, so the `+` menu the step after it
/// opened is put away where the user walks back to it.
void _composerShown(BuildContext context) =>
    _chatShown(context, () => _popCurrent(const [composerMenuAnchor]));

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

/// The steps on the chat's own pages point at the sidebar and the drawers over
/// the chat, so one of them closing the other's drawer leaves the chat as the
/// step found it: the sidebar out, and no drawer in front of it.
void _projectPageShown(BuildContext _) {
  _closeDrawerOverChat();
  _revealSidebar();
}

/// A context inside the app shell, for the sidebar's frame: the guide's own
/// context sits above it, in the root overlay.
BuildContext? get _frameContext =>
    Anchors.contextOf(chatTitleAnchor) ??
    Anchors.contextOf(chatAnchor) ??
    Anchors.contextOf(composerAnchor) ??
    Anchors.contextOf(projectSwitcherAnchor);

/// The new-project step points at the palette's own button, so the page the
/// same step fills in is closed when a walk back to it finds it open.
void _newProjectShown() => _popCurrent(const [newProjectNameAnchor]);

/// The settings step comes after the composer's: the trigger the pick left in
/// the composer is cleared, which closes its menu, and Settings is opened over
/// the chat.
void _settingsStepShown(BuildContext context) {
  _chatShown(context);
  _composerOnScreen()?.clearDraft();
  _openSettings(context);
}

/// The settings step comes next, so Settings is opened over the chat.
void _openSettings(BuildContext context) {
  if (_settingsShown) return;
  openSettings(context);
}

/// Whether the `+` menu is up, read off one of its entries.
bool get _composerMenuOpen =>
    Anchors.boxOf(composerItemAnchor(ComposerAction.attachImage)) != null;

/// The composer menu step comes next, so the menu it points into is opened.
void _openComposerMenu() {
  if (_composerMenuOpen) return;
  _composerOnScreen()?.openMenu();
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

/// The composer's `/` or `@` menu: fires [tutorialCompletionMenuShown] once the
/// user's pick opens one, whichever entry they picked.
class _CompletionMenuWatch {
  _CompletionMenuWatch() {
    Anchors.addListener(_check);
  }

  bool _fired = false;
  bool _pending = false;
  bool _closed = false;

  /// A menu is built before the frame that gives its anchors a box, so look
  /// for one once that frame has been laid out.
  void _check() {
    if (_closed || _fired || _pending) return;
    _pending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pending = false;
      if (_closed || _fired) return;
      final shown =
          Anchors.boxOf(completionMenuAnchor(CompletionKind.agent)) != null ||
          Anchors.boxOf(completionMenuAnchor(CompletionKind.skill)) != null;
      if (!shown) return;
      _fired = true;
      TutorialSignals.fire(tutorialCompletionMenuShown);
    });
  }

  void close() {
    _closed = true;
    Anchors.removeListener(_check);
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
