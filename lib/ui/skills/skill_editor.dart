import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/store/prompts/skill_import.dart"
    show skillDirectory;
import "package:entoli_core/view/workspace/workspace_page.dart";

import "../../app/prompts/skill_files.dart";
import "../../providers.dart";

/// The workspace explorer over [name]'s folder in [project]. The skills
/// directory is read-only between the app's writes, so each of the
/// explorer's writes unlocks it for that write alone.
Route<void> skillEditorRoute(WidgetRef ref, String name, {String? project}) {
  final config = ref.read(appConfigProvider);
  final files = SkillFiles(config);
  return MaterialPageRoute<void>(
    builder: (_) => WorkspacePage(
      root: skillDirectory(config, name, project: project),
      title: name,
      writeGuard: (write) => files.whileWritable(write, target: project),
    ),
  );
}
