import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/shell.dart" show isTildePath;
import "package:entoli_core/model/work_folders.dart" show FolderRefusal;
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/busy.dart";
import "package:entoli_core/view/widgets/dialogs.dart";

import "../../app/project_edits.dart";
import "../../core/l10n/translation.dart";
import "add_button_row.dart";
import "editable_row.dart";
import "section_header.dart";

/// Folders from the platform's picker, under a header: each removable, and one
/// the turn would not be granted said so.
class FolderSection extends ConsumerWidget {
  const FolderSection({
    super.key,
    required this.project,
    required this.title,
    required this.description,
    required this.empty,
    required this.folders,
    required this.pickLabel,
    required this.pickIcon,
    required this.onPick,
    required this.onRemove,
    this.inset = defaultInset,
  });

  /// The settings page's inset, where a row keeps ListTile's own 16/24.
  static const defaultInset = 16.0;

  /// The project whose workspace a folder must not hold; null before a project
  /// has a name.
  final String? project;
  final String title;
  final String description;
  final String empty;
  final List<String> folders;
  final String pickLabel;
  final IconData pickIcon;
  final Future<FolderRefusal?> Function() onPick;
  final Future<void> Function(String folder) onRemove;

  /// The horizontal inset of every part, for a page that insets its own list
  /// to a different width.
  final double inset;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final edits = ref.read(projectEditsProvider);
    final tr = context.tr;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(
          title,
          description: description,
          padding: EdgeInsets.fromLTRB(inset, 16, inset, 4),
        ),
        if (folders.isEmpty)
          Padding(
            padding: EdgeInsets.fromLTRB(inset, 8, inset, 0),
            child: mutedParagraph(context, empty),
          ),
        for (final folder in folders)
          EditableRow(
            title: folder,
            // A `~` path is the turn's to resolve.
            subtitle: isTildePath(folder)
                ? null
                : edits.refusal(project, folder)?.row.said(tr),
            removeLabel: tr.shell.removeFolder(folder: folder),
            onRemove: () => guarded(context, () => onRemove(folder)),
            // The settings page's inset leaves ListTile its own 16/24.
            contentPadding: inset == defaultInset
                ? null
                : EdgeInsetsDirectional.only(start: inset, end: inset),
          ),
        AddButtonRow(
          inset: inset,
          child: OutlinedButton.icon(
            icon: Icon(pickIcon),
            label: Text(pickLabel),
            onPressed: () => guarded(context, () async {
              final refused = await onPick();
              if (refused != null && context.mounted) {
                say(context, refused.message.said(tr));
              }
            }),
          ),
        ),
      ],
    );
  }
}
