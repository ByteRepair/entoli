import "package:flutter/material.dart" show FontStyle, IconData, TextStyle;
import "package:path/path.dart" as p;

import "builtin_project.dart";
import "bundled_project_prompts.dart";
import "bundled_prompt_file.dart";
import "l10n/translation.dart";
import "offline_project.dart";
import "settings/origin.dart";

/// A project is a directory holding its chats and a shared workspace; `null` is
/// the default project, and a built-in's name is refused so one cannot be
/// created, renamed or deleted.
final defaultProjectLabel = Phrase((tr) => tr.common.defaultLabel);

/// The default project's directory, and so a name no other project may have.
const defaultProjectDir = "default";

/// A project and the device it is on ([device] null is this one); the same
/// name on two devices is two directories, so this pair is what a selection is
/// made by, and paths are built for this device's only. A record, for the
/// value equality a selection and a provider key both want.
typedef ProjectRef = ({String? device, String? project});

/// What [project] is on its own device: itself, but for where a paired
/// device's chats are kept here, which is that device's project.
String? homeProject(String? project) {
  final offline = OfflineProject.parse(project);
  if (offline == null) return project;
  return offline.directory == defaultProjectDir ? null : offline.directory;
}

/// What a turn is told where its chat is a copy kept of a paired device's.
String get offlineCopyNote => bundledPromptFileOf(
  bundledSystemPrompts,
  defaultProjectDir,
  "offline-copy",
)!.content;

ProjectRef localProject(String? project) => (device: null, project: project);

/// Where a project's settings live: its device's, or this one's for its own.
extension ProjectRefOrigin on ProjectRef {
  SettingsOrigin get origin =>
      device == null ? SettingsOrigin.here : SettingsOrigin.device(device!);
}

String projectLabel(String? project) => projectName(englishWords, project);

/// [projectLabel] as it is drawn: the default's and a built-in's translated,
/// a user's own name as typed.
String projectName(Translations tr, String? project) {
  final home = homeProject(project);
  return home == null
      ? defaultProjectLabel.said(tr)
      : builtinProjectOf(home)?.label.said(tr) ?? home;
}

/// Whether [project] runs Omada; the default project — which has no settings
/// page for one — is false whatever a hand-written `project.json` says, and
/// every caller asks this so they cannot disagree.
bool omadaFor(String? project, {required bool projectOmada}) {
  final home = homeProject(project);
  if (home == null) return false;
  return builtinProjectOf(home)?.omada ?? projectOmada;
}

/// The style an Omada project's label is drawn in; null is the label's own
/// style.
TextStyle? projectLabelStyle(bool omada) =>
    omada ? const TextStyle(fontStyle: FontStyle.italic) : null;

/// The icon a project's badge or menu row shows beside its label, or null; only
/// a built-in ships one.
IconData? projectIcon(String? project) => builtinProjectOf(project)?.icon;

/// The empty-chat screen's question when no built-in ships its own.
final defaultEmptyChatQuestion = Phrase(
  (tr) => tr.model.whatWouldYouLikeToDiscuss,
);

/// What a project's description is for, said under the field wherever one is
/// written.
final projectDescriptionHelp = Phrase((tr) => tr.model.whatANewChatIn);

/// The question the empty-chat screen asks: a built-in's own, else the
/// description where it set one — empty included, asking nothing — else the
/// default.
String? emptyChatQuestionFor(
  Translations tr,
  String? project, {
  required String? description,
}) {
  final builtIn = builtinProjectOf(project)?.emptyChatQuestion;
  if (builtIn != null) return builtIn.said(tr);
  if (description == null) return defaultEmptyChatQuestion.said(tr);
  return description.trim().isEmpty ? null : description;
}

/// Every project there is, the default first, then built-ins, then the user's,
/// in the order menus offer them and a chat is looked for in.
List<String?> everyProject(List<String> named) => [
  null,
  for (final builtIn in builtinProjects) builtIn.dir,
  ...named,
];

/// A stored project name read against the projects there are; a name since
/// deleted is the default project, and a built-in's always resolves to itself.
String? projectOrDefault(String? named, List<String> existing) =>
    named != null && (isBuiltinProject(named) || existing.contains(named))
    ? named
    : null;

/// One directory under `projects/` and nothing else, the default's and
/// built-ins' names included (see [isProjectName]); restated in Kotlin by
/// `WorkspaceProvider`.
bool isProjectDirName(String name) =>
    name.isNotEmpty && !name.startsWith(".") && name == p.basename(name);

/// A name the user may create a project with: the directory shape, minus the
/// default's and the built-ins' names.
bool isProjectName(String name) =>
    isProjectDirName(name) &&
    name.toLowerCase() != defaultProjectDir &&
    !isOfflineProject(name) &&
    !isBuiltinProject(name);

/// Whether [project] has a project settings page; the sidebar's settings gear
/// reads this for every project kind.
bool projectHasSettingsPage(String? project) {
  if (project == null) return false;
  final spec = builtinProjectOf(project);
  if (spec != null) return spec.hasSettingsPage;
  return isProjectName(project);
}

/// Whether a project's skills and agents directories are the user's to write
/// into; false for a built-in, whose entries are the spec's.
bool promptsDirUserWritable(String? project) => !isBuiltinProject(project);

/// The directory name for what the user typed, or null if nothing usable is
/// left; deliberately strict, as it ends up as a `cd` target in commands the
/// model writes.
String? projectNameFrom(String typed) {
  var name = typed.trim().replaceAll(RegExp(r"[^A-Za-z0-9._ -]"), "-");
  name = name.replaceAll(RegExp(r"\s+"), "-").replaceAll(RegExp(r"-{2,}"), "-");
  name = name.replaceAll(RegExp(r"^[.-]+|[.-]+$"), "");
  if (name.length > 64) name = name.substring(0, 64);
  return isProjectName(name) ? name : null;
}
