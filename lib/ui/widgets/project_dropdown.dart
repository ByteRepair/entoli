import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/project.dart";
import "package:entoli_core/view/translation.dart";

import "../../app/projects.dart" show projectName;
import "../../providers.dart";
import "enabled_rows.dart";
import "resettable_field.dart";

/// A field picking one of every project, the default first, under its
/// caption: where a new chat goes. A name since deleted reads as the default
/// project.
/// `InstallDestination` is the compact one beside an Install button, over the
/// user's own projects alone.
class ProjectDropdown extends ConsumerWidget {
  const ProjectDropdown({
    super.key,
    required this.value,
    required this.onChanged,
    this.label,
    this.reset,
  });

  final String? value;
  final ValueChanged<String?> onChanged;
  final String? label;
  final Reset? reset;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final named = ref.watch(projectListProvider).value ?? const <String>[];
    final value = projectOrDefault(this.value, named);
    return LabelledField(
      label: label ?? context.tr("Project"),
      child: ResettableField(
        reset: reset,
        child: DropdownButtonFormField<String?>(
          key: ValueKey(value),
          initialValue: value,
          isExpanded: true,
          items: [
            for (final project in everyProject(named))
              DropdownMenuItem(
                value: project,
                child: Text(projectName(context.tr, project)),
              ),
          ],
          onChanged: EnabledRows.of(context) ? onChanged : null,
        ),
      ),
    );
  }
}
