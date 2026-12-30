/// The ids the app's [Anchor]s carry, named for what they mark rather
/// than for what asks, so a widget needs nothing of what points at it.
library;

import "package:entoli_core/model/models.dart" show CompletionKind;

import "../app/composer.dart" show ComposerAction;
import "settings/settings_category.dart" show SettingsCategory;

/// The conversation: every message in the chat and the composer under them.
const chatAnchor = "chat";

/// The composer bar as a whole.
const composerAnchor = "composer";

/// The composer's message box and its send button.
const composerFieldAnchor = "composer-field";
const composerSendAnchor = "composer-send";

/// The menu the composer's `+` button opens. Every entry carries it, so the
/// box it names is the whole menu.
const composerMenuAnchor = "composer-menu";

/// One entry of that menu.
String composerItemAnchor(ComposerAction action) =>
    "composer-item-${action.name}";

/// The list a `/` or `@` menu opens, by the kind of trigger that opened it.
String completionMenuAnchor(CompletionKind kind) =>
    "completion-menu-${kind.name}";

/// One category in Settings' own list — the profile card for
/// [SettingsCategory.profile].
String settingsCategoryAnchor(SettingsCategory category) =>
    "settings-category-${category.name}";

/// That list as a whole, the profile card and every row under it.
const settingsCategoriesAnchor = "settings-categories";

/// The project switcher at the top of the sidebar.
const projectSwitcherAnchor = "project-switcher";

/// The listed projects in the project switcher, built-in and the user's own.
const projectsAreaAnchor = "projects-area";

/// One project's row in the switcher; null names the default project.
String projectRowAnchor(String? project) =>
    "project-row-${project ?? "default"}";

/// The button in the switcher that opens the new-project page.
const newProjectAnchor = "new-project";

/// The new-project page's fields, Omada switch and Create button.
const newProjectNameAnchor = "new-project-name";
const newProjectDescriptionAnchor = "new-project-description";
const newProjectOmadaAnchor = "new-project-omada";
const newProjectCreateAnchor = "new-project-create";

/// The open chat's title bar, which opens its settings.
const chatTitleAnchor = "chat-title";

/// The chat settings row that opens the chat's own workspace.
const chatWorkspaceAnchor = "chat-workspace";

/// The project's buttons beside the sidebar's switcher: its workspace, its
/// memories and its settings page.
const projectWorkspaceAnchor = "project-workspace";
const projectMemoriesAnchor = "project-memories";
const projectSettingsButtonAnchor = "project-settings-button";

/// The project settings page's body and its Delete Project button.
const projectSettingsPanelAnchor = "project-settings-panel";
const deleteProjectAnchor = "delete-project";

/// The confirm button of the dialog Delete Project opens.
const dialogConfirmAnchor = "dialog-confirm";
