import "package:flutter/material.dart";
import "package:entoli_core/model/project.dart" show projectName;
import "package:entoli_core/model/models.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/drawer_route.dart";
import "package:entoli_core/view/widgets/page_bar.dart";

import "../../app/settings/scope.dart";
import "agents_settings.dart";
import "skills_settings.dart";

/// A project's own skills or agents as a page of their own. The list owns
/// the scroll, so its footer stays pinned to the bottom.
class ProjectPromptsPage extends StatelessWidget {
  const ProjectPromptsPage({super.key, required this.kind, required this.at});

  final CompletionKind kind;
  final ProjectAddress at;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: PageBar(
      title: kind.label.said(context.tr),
      subtitle: projectName(context.tr, at.project),
    ),
    body: SafeArea(
      child: switch (kind) {
        CompletionKind.skill => SkillsSettings(at: at),
        CompletionKind.agent => AgentsSettings(at: at),
      },
    ),
  );
}

Future<void> openProjectPrompts(
  BuildContext context,
  CompletionKind kind,
  ProjectAddress at,
) => openDrawer(context, (_) => ProjectPromptsPage(kind: kind, at: at));
