import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "package:entoli_core/model/config.dart";
import "../../core/l10n/phrases.dart";
import "../../data/prompts/prompt_export.dart";
import "package:entoli_core/model/link_bytes.dart" show appLinkMaxLength;
import "package:entoli_core/model/models.dart";
import "package:entoli_core/view/translation.dart";
import "../../providers.dart";
import "package:entoli_core/view/widgets/dialogs.dart";

/// The end of a skills or agents row: Copy install link, then Export, each
/// run through [guard]. Where not [linkable] the link's place is kept, so
/// Export stands where it does on every other row.
class PromptRowActions extends ConsumerWidget {
  const PromptRowActions({
    super.key,
    required this.kind,
    required this.name,
    required this.project,
    required this.guard,
    this.linkable = true,
  });

  final CompletionKind kind;
  final String name;
  final String? project;
  final Future<void> Function(Future<void> Function() work) guard;
  final bool linkable;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (linkable)
          IconButton(
            icon: const Icon(Icons.link),
            tooltip: context.tr(SettingsPhrase.copyInstallLinkForName, {
              "name": name,
            }),
            onPressed: () => guard(
              () => _copyInstallLink(
                context,
                ref.read(appConfigProvider),
                kind,
                name,
                project: project,
              ),
            ),
          )
        else
          const SizedBox(width: 48),
        IconButton(
          icon: const Icon(Icons.download),
          tooltip: context.tr(SettingsPhrase.exportName, {"name": name}),
          onPressed: () => guard(
            () => exportAndSave(
              ref.read(appConfigProvider),
              ref.read(backupHandoffProvider),
              kind,
              name,
              tr: context.tr,
              project: project,
            ),
          ),
        ),
      ],
    );
  }
}

/// The entry as an `entoli://` link on the clipboard. One too long for every
/// platform to hand over is refused here, where the user can still export
/// the file instead, rather than arriving cut short at the other end.
Future<void> _copyInstallLink(
  BuildContext context,
  AppConfig config,
  CompletionKind kind,
  String name, {
  String? project,
}) async {
  final link = await installLinkOf(config, kind, name, project: project);
  if (!context.mounted) return;
  if (link.length > appLinkMaxLength) {
    say(context, context.tr(SettingsPhrase.nameIsTooBigFor, {"name": name}));
    return;
  }
  await copyToClipboard(
    context,
    link,
    said: context.tr(SettingsPhrase.copiedAnInstallLinkFor, {"name": name}),
  );
}

/// One skill or agent in a library list: its name, what it says of itself,
/// and the trailing slot — edit and remove where it is this level's own, the
/// level it comes from where not, a warning where it did not load, then
/// [PromptRowActions] where its files are here. The variable part stands
/// first and the actions last: the slot is right-aligned, so nothing flashes
/// sideways when the scan lands.
class PromptLibraryRow extends StatelessWidget {
  const PromptLibraryRow({
    super.key,
    required this.kind,
    required this.name,
    required this.project,
    required this.guard,
    this.leading,
    this.subtitle,
    this.onTap,
    this.onEdit,
    this.onRemove,
    this.origin,
    this.warning = false,
    this.actions = true,
    this.linkable = true,
  });

  final CompletionKind kind;
  final String name;
  final String? project;
  final Future<void> Function(Future<void> Function() work) guard;
  final Widget? leading;
  final String? subtitle;
  final VoidCallback? onTap;
  final VoidCallback? onEdit;

  /// Where the entry is this level's own to remove.
  final VoidCallback? onRemove;

  /// Where it comes from, shown where it is not this level's own.
  final String? origin;
  final bool warning;

  /// Whether its files are on this device to export and link.
  final bool actions;
  final bool linkable;

  @override
  Widget build(BuildContext context) {
    final subtitle = this.subtitle;
    final origin = this.origin;
    return ListTile(
      dense: true,
      leading: leading,
      title: Text(name),
      subtitle: subtitle == null
          ? null
          : Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
      onTap: onTap,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (onEdit case final edit?)
            IconButton(
              icon: const Icon(Icons.edit_outlined),
              tooltip: context.tr(SettingsPhrase.editName, {"name": name}),
              onPressed: edit,
            ),
          if (onRemove case final remove?)
            IconButton(
              icon: const Icon(Icons.close),
              tooltip: context.tr(SettingsPhrase.removeName, {"name": name}),
              onPressed: remove,
            )
          else if (origin != null)
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: Text(origin),
            ),
          if (warning)
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: Icon(
                Icons.warning_amber_rounded,
                size: 20,
                color: Theme.of(context).colorScheme.error,
              ),
            ),
          if (actions)
            PromptRowActions(
              kind: kind,
              name: name,
              project: project,
              guard: guard,
              linkable: linkable,
            ),
        ],
      ),
    );
  }
}
