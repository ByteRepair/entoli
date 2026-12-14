/// The projects the start page, the switcher and the sidebar list, grouped by
/// name across this device and the paired ones where Settings > General >
/// Combined project view is on.
library;

import "package:collection/collection.dart";
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/project.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../providers.dart";
import "remote_projects.dart";
import "selection.dart";

/// A project as the lists show it: one device's, or in the combined view
/// every device's of one name. By value and without chat counts, so a list
/// of them stands still while a mirrored chat changes.
class ProjectGroup {
  const ProjectGroup(
    this.name, {
    this.here = false,
    this.elsewhere = const [],
    this.device,
    this.omadaElsewhere = false,
  });

  /// Null is the default project.
  final String? name;

  /// Whether this device has a project of [name] in it.
  final bool here;

  /// The paired devices' projects in it.
  final List<ProjectRef> elsewhere;

  /// The paired device it is listed under, by name, where it is that
  /// device's alone; null where it is named by its name.
  final String? device;

  final bool omadaElsewhere;

  /// What picking it selects, which is where a new chat goes: this device's
  /// project where it has one.
  ProjectRef get home => here ? localProject(name) : elsewhere.first;

  bool holds(ProjectRef at) =>
      (here && at == localProject(name)) || elsewhere.contains(at);

  /// Whether it runs Omada; null asks this device, whose project it is.
  bool? get omada => here ? null : omadaElsewhere;

  String label(Translations tr) => switch (device) {
    null => projectName(tr, name),
    final device => remoteLabel(tr, device, name),
  };

  @override
  bool operator ==(Object other) =>
      other is ProjectGroup &&
      other.name == name &&
      other.here == here &&
      other.device == device &&
      other.omadaElsewhere == omadaElsewhere &&
      const ListEquality<ProjectRef>().equals(other.elsewhere, elsewhere);

  @override
  int get hashCode => Object.hash(
    name,
    here,
    device,
    omadaElsewhere,
    Object.hashAll(elsewhere),
  );
}

/// Every project there is to open: this device's in its order, each a group,
/// and the paired devices' either folded into the group of their name or
/// listed [apart] under their device.
class ProjectListing {
  ProjectListing({
    required List<String> named,
    required List<RemoteEntry> remotes,
    required this.combined,
  }) : groups = combined
           ? _byName(named, remotes)
           : [for (final p in everyProject(named)) ProjectGroup(p, here: true)],
       apart = combined
           ? const []
           : [
               for (final entry in remotes)
                 ProjectGroup(
                   entry.scope.project,
                   elsewhere: [entry.scope],
                   device: entry.device,
                   omadaElsewhere: entry.omada,
                 ),
             ];

  /// Whether projects of one name are one group.
  final bool combined;

  final List<ProjectGroup> groups;

  /// The paired devices' projects, one group each, where not [combined].
  final List<ProjectGroup> apart;

  /// The group [at] is in; a project not listed yet is one of its own.
  ProjectGroup groupOf(ProjectRef at) =>
      [...groups, ...apart].firstWhereOrNull((group) => group.holds(at)) ??
      switch (at.device) {
        null => ProjectGroup(at.project, here: true),
        final device => ProjectGroup(
          at.project,
          elsewhere: [at],
          device: combined ? null : device,
        ),
      };

  /// What should be selected in place of [at]: in the combined view the
  /// group of its name, at this device's project where it has one; else [at]
  /// where it is listed. Null is a paired device's project not there to open.
  ProjectRef? placeOf(ProjectRef at) {
    if (combined) {
      final group = groups.firstWhereOrNull((g) => g.name == at.project);
      if (group != null) {
        return group.here || !group.holds(at) ? group.home : at;
      }
    } else if (apart.any((group) => group.holds(at))) {
      return at;
    }
    return at.device == null ? at : null;
  }

  /// This device's projects first, then those only paired devices have, by
  /// name.
  static List<ProjectGroup> _byName(
    List<String> named,
    List<RemoteEntry> remotes,
  ) {
    final byName = remotes.groupListsBy((entry) => entry.scope.project);
    final local = everyProject(named);
    final onlyElsewhere = byName.keys.whereType<String>().toSet()
      ..removeAll(local);
    ProjectGroup group(String? name, {bool here = false}) {
      final entries = byName[name] ?? const [];
      return ProjectGroup(
        name,
        here: here,
        elsewhere: [for (final entry in entries) entry.scope],
        omadaElsewhere: entries.any((entry) => entry.omada),
      );
    }

    return [
      for (final p in local) group(p, here: true),
      for (final p in onlyElsewhere.sorted(
        (a, b) => a.toLowerCase().compareTo(b.toLowerCase()),
      ))
        group(p),
    ];
  }

  @override
  bool operator ==(Object other) =>
      other is ProjectListing &&
      other.combined == combined &&
      const ListEquality<ProjectGroup>().equals(other.groups, groups) &&
      const ListEquality<ProjectGroup>().equals(other.apart, apart);

  @override
  int get hashCode =>
      Object.hash(combined, Object.hashAll(groups), Object.hashAll(apart));
}

final projectListingProvider = Provider<ProjectListing>(
  (ref) => ProjectListing(
    named: ref.watch(projectListProvider).value ?? const [],
    remotes: ref.watch(remoteEntriesProvider),
    combined: ref.watch(
      appSettingsProvider.select((s) => s.combinedProjectView),
    ),
  ),
);

/// The group of the project the sidebar is showing: whose chats it lists.
final shownProjectProvider = Provider<ProjectGroup>(
  (ref) => ref
      .watch(projectListingProvider)
      .groupOf(ref.watch(selectedProjectProvider)),
);

/// Moves the selection to where [ProjectListing.placeOf] says, and so to this
/// device's default once a paired device's project is not there to open. The
/// chat on screen stays: it is never one of that project's, which being read
/// would keep there. Listened to in `main`: the listing it hears is a
/// computed one, which stands still under a provider only read.
final placeSelectedProjectProvider = Provider<void>((ref) {
  final selected = ref.watch(selectedProjectProvider);
  ref.listen(
    projectListingProvider.select((listing) => listing.placeOf(selected)),
    (_, place) {
      if (place == selected) return;
      ref
          .read(selectedProjectProvider.notifier)
          .select(place ?? localProject(null));
    },
  );
});
