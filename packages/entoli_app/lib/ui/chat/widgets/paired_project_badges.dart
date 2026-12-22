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

/// The new-chat screen's badges for the paired devices' projects, where the
/// combined project view does not fold them into this device's; a device's
/// default is a project like any other here.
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

class ProjectBadge extends StatelessWidget {
  const ProjectBadge(
    this.project, {
    required this.selected,
    required this.onSelected,
    required this.omada,
    super.key,
  });

  final String? project;
  final bool selected;
  final ValueChanged<bool> onSelected;

  final bool omada;

  @override
  Widget build(BuildContext context) {
    final icon = projectIcon(project);
    return ToggleChip(
      leading: icon == null ? null : Icon(icon, size: 18),
      label: Text(
        projectName(context.tr, project),
        style: projectLabelStyle(omada),
      ),
      selected: selected,
      onSelected: onSelected,
    );
  }
}
