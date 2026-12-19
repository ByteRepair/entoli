/// The pages a project has beside its chats, opened by the buttons beside the
/// sidebar's switcher and by the app's Project menu. Which it has is
/// `Project`'s.
library;

import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/project.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/drawer_route.dart";
import "package:entoli_core/view/workspace/workspace_page.dart";

import "../core/l10n/translation.dart";
import "../providers.dart";
import "memory/memory_page.dart";
import "sidebar/project_settings_page.dart";

void openProjectWorkspace(BuildContext context, WidgetRef ref, ProjectRef at) =>
    openWorkspace(
      context,
      root: ref
          .read(appConfigProvider)
          .projectWorkspaceDir(project: at.project),
      title: context.tr.shell.projectWorkspace(
        project: projectName(context.tr, at.project),
      ),
    );

/// The memories page for [at]: its own store where it keeps memories of its
/// own, else its device's default project's, the way its turns resolve them.
void openProjectMemories(BuildContext context, ProjectRef at) =>
    openMemories(context, project: at, title: context.tr.shell.memories);

void openProjectSettings(BuildContext context, ProjectRef at) => openDrawer(
  context,
  (_) => ProjectSettingsPage(project: at.project!, device: at.device),
);
