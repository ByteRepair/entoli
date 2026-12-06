import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/project.dart";

import "../../providers.dart";
import "resettable_field.dart";

/// A field picking one of every project, the default first, under its
/// caption: where a new chat goes. A name since deleted reads as the default
/// project. [onReset], where given, clears what the level holds.
/// `InstallDestination` is the compact one beside an Install button, over the
/// user's own projects alone.
class ProjectDropdown extends ConsumerWidget {
  const ProjectDropdown({
    super.key,
    required this.value,
    required this.onChanged,
    this.label = "Project",
    this.onReset,
  });

  final String? value;
  final ValueChanged<String?> onChanged;
  final String label;
  final VoidCallback? onReset;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final named = ref.watch(projectListProvider).value ?? const <String>[];
    final value = projectOrDefault(this.value, named);
    return LabelledField(
      label: label,
      child: ResettableField(
        onReset: onReset,
        child: DropdownButtonFormField<String?>(
          key: ValueKey(value),
          initialValue: value,
          isExpanded: true,
          items: [
            for (final project in everyProject(named))
              DropdownMenuItem(
                value: project,
                child: Text(projectLabel(project)),
              ),
          ],
          onChanged: onChanged,
        ),
      ),
    );
  }
}
