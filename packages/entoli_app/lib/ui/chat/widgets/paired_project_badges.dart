import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/project.dart";
import "package:entoli_core/view/chat/widgets/omada_separator.dart";
import "package:entoli_core/view/translation.dart";

import "../../../core/l10n/translation.dart";
import "../../../data/sync/peers.dart" show PeerStatus;
import "../../../providers.dart";
import "../../selection.dart";
import "../../../app/project_groups.dart";
import "../../widgets/chip_row.dart";
import "../../widgets/toggle_chip.dart";

/// The new-chat screen's badges for the projects of the devices paired with
/// this one, where the combined project view does not fold them into this
/// device's: under a line naming each device, every project it last listed —
/// its default included, which here is a project like any other rather than
/// nothing selected — as a [ChoiceChip] the way this device's badges are.
/// Ticking one is [selectProject], the sidebar switcher's own action;
/// unticking it is back to this device's default.
class PairedProjectBadges extends ConsumerWidget {
  const PairedProjectBadges({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final peers = ref.watch(syncPeersProvider);
    final selected = ref.watch(selectedProjectProvider);
    final groups = ref.watch(projectListingProvider).apart;
    final devices = {for (final g in groups) g.home.device!};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final device in devices) ...[
          ConversationSeparator(
            text: peers[device]?.status == PeerStatus.online
                ? peers[device]?.name ?? device
                : context.tr.chat.deviceOffline(
                    device: peers[device]?.name ?? device,
                  ),
          ),
          ChipRow(
            entries: [
              for (final group in groups)
                if (group.home.device == device)
                  ChipRowEntry(
                    key: ValueKey(group.home),
                    child: ProjectBadge(
                      group.name,
                      omada: group.omada,
                      selected: group.holds(selected),
                      onSelected: (on) => selectProject(
                        ref,
                        on ? group.home : localProject(null),
                      ),
                    ),
                  ),
            ],
          ),
        ],
      ],
    );
  }
}

/// A project's badge: its built-in icon where it has one, then its name in
/// the style that says whether it runs Omada.
class ProjectBadge extends ConsumerWidget {
  const ProjectBadge(
    this.project, {
    required this.selected,
    required this.onSelected,
    this.omada,
    super.key,
  });

  final String? project;
  final bool selected;
  final ValueChanged<bool> onSelected;

  /// Whether [project] runs Omada; null asks this device, which is wrong for
  /// a paired device's project of the same name.
  final bool? omada;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final icon = projectIcon(project);
    return ToggleChip(
      leading: icon == null ? null : Icon(icon, size: 18),
      label: Text(
        projectName(context.tr, project),
        style: projectLabelStyle(omada ?? ref.watch(omadaOnProvider(project))),
      ),
      selected: selected,
      onSelected: onSelected,
    );
  }
}
