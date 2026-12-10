/// Which pages a project has beside its chats: the buttons beside the
/// sidebar's switcher and the app's Project menu. The
/// default project has no settings page, so its workspace and its memories;
/// a built-in the halves its spec says it has, plus a settings page where
/// its spec says it has one worth opening; a user's project its settings
/// page. A paired device's has no workspace here.
library;

import "package:entoli_core/model/builtin_project.dart";
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/project.dart";

bool projectHasWorkspace(ProjectRef at) =>
    at.device == null &&
    (builtinProjectOf(at.project)?.sharedWorkspace ?? true);

bool projectHasMemories(ProjectRef at) =>
    builtinProjectOf(at.project)?.memory != MemoryPolicy.off;

bool projectHasSettings(ProjectRef at) => projectHasSettingsPage(at.project);

/// [project]'s name as drawn: the default's and a built-in's label translated,
/// a user's own name as typed.
String projectName(Translation tr, String? project) =>
    project == null || builtinProjectOf(project) != null
    ? tr(projectLabel(project))
    : project;
