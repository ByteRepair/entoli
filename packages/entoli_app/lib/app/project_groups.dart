/// The projects the start page, the switcher and the sidebar list, grouped by
/// name across this device and the paired ones where Settings > General >
/// Combined project view is on.
library;

import "package:collection/collection.dart";
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/project.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../providers.dart";
import "../data/sync/peers.dart" show PeerStatus;
import "remote_projects.dart";
import "selection.dart";

/// A project as the lists show it: one device's, or in the combined view
/// every device's of one name; by value and without chat counts, so a list
/// of them stands still while a mirrored chat changes.
class ProjectGroup {
  const ProjectGroup(
    this.name, {
    this.here = false,
    this.elsewhere = const [],
    this.deviceName,
    this.omada = false,
  }) : assert(here || elsewhere.length > 0, "a group holds a project");

  /// Null is the default project.
  final String? name;

  final bool here;

  final List<ProjectRef> elsewhere;

  /// What the paired device it is listed under is called, where it is that
  /// device's alone; null where it goes by its own name.
  final String? deviceName;

  /// Whether it runs Omada: this device's where it is here.
  final bool omada;

  /// What picking it selects, which is where a new chat goes: this device's
  /// project where it has one.
  ProjectRef get home => places.first;

  /// Every device's project in it, this device's first.
  List<ProjectRef> get places => [if (here) localProject(name), ...elsewhere];

  bool holds(ProjectRef at) => places.contains(at);

  String label(Translations tr) => switch (deviceName) {
    null => projectName(tr, name),
    final device => remoteLabel(tr, device, name),
  };

  @override
  bool operator ==(Object other) =>
      other is ProjectGroup &&
      other.name == name &&
      other.here == here &&
      other.deviceName == deviceName &&
      other.omada == omada &&
      const ListEquality<ProjectRef>().equals(other.elsewhere, elsewhere);

  @override
  int get hashCode =>
      Object.hash(name, here, deviceName, omada, Object.hashAll(elsewhere));
}

/// Every project there is to open: this device's in its order, each a group,
/// and the paired devices', which the two views place differently.
sealed class ProjectListing {
  const ProjectListing._(this.groups, this.apart);

  /// [named] is this device's projects and [omada] those of them running it.
  factory ProjectListing({
    required List<String> named,
    required List<RemoteEntry> remotes,
    required bool combined,
    Set<String?> omada = const {},
  }) {
    final here = [
      for (final name in everyProject(named))
        ProjectGroup(name, here: true, omada: omada.contains(name)),
    ];
    return combined
        ? CombinedListing(here, remotes)
        : PerDeviceListing(here, remotes);
  }

  final List<ProjectGroup> groups;

  /// The paired devices' projects listed under their device, one group each.
  final List<ProjectGroup> apart;

  /// The group [at] is in; a project not listed yet is one of its own.
  ProjectGroup groupOf(ProjectRef at) =>
      [...groups, ...apart].firstWhereOrNull((group) => group.holds(at)) ??
      (at.device == null
          ? ProjectGroup(at.project, here: true)
          : _unlisted(at));

  /// What should be selected in place of [at], null where [at] is a paired
  /// device's project not there to open; this device's are always their own.
  ProjectRef? placeOf(ProjectRef at) => at.device == null ? at : _placeOf(at);

  ProjectGroup _unlisted(ProjectRef at);

  ProjectRef? _placeOf(ProjectRef at);

  @override
  bool operator ==(Object other) =>
      other is ProjectListing &&
      other.runtimeType == runtimeType &&
      const ListEquality<ProjectGroup>().equals(other.groups, groups) &&
      const ListEquality<ProjectGroup>().equals(other.apart, apart);

  @override
  int get hashCode =>
      Object.hash(runtimeType, Object.hashAll(groups), Object.hashAll(apart));
}

/// Projects of one name are one group: this device's first, then those only
/// paired devices have, by name.
class CombinedListing extends ProjectListing {
  CombinedListing(List<ProjectGroup> here, List<RemoteEntry> remotes)
    : super._(_byName(here, remotes), const []);

  @override
  ProjectGroup _unlisted(ProjectRef at) =>
      ProjectGroup(at.project, elsewhere: [at]);

  /// Its group's home, but for a project only paired devices have, which
  /// stays on the one it was picked on.
  @override
  ProjectRef? _placeOf(ProjectRef at) {
    final group = groups.firstWhereOrNull((g) => g.name == at.project);
    if (group == null) return null;
    return !group.here && group.holds(at) ? at : group.home;
  }

  static List<ProjectGroup> _byName(
    List<ProjectGroup> here,
    List<RemoteEntry> remotes,
  ) {
    final byName = remotes.groupListsBy((entry) => entry.scope.project);
    List<ProjectRef> placesOf(String? name) => [
      for (final entry in byName[name] ?? const <RemoteEntry>[]) entry.scope,
    ];
    final onlyElsewhere = byName.keys.whereType<String>().toSet()
      ..removeAll(here.map((group) => group.name));
    return [
      for (final group in here)
        ProjectGroup(
          group.name,
          here: true,
          elsewhere: placesOf(group.name),
          omada: group.omada,
        ),
      for (final name in onlyElsewhere.sortedBy((name) => name.toLowerCase()))
        ProjectGroup(
          name,
          elsewhere: placesOf(name),
          omada: byName[name]!.any((entry) => entry.omada),
        ),
    ];
  }
}

class PerDeviceListing extends ProjectListing {
  PerDeviceListing(List<ProjectGroup> here, List<RemoteEntry> remotes)
    : super._(here, [
        for (final entry in remotes)
          ProjectGroup(
            entry.scope.project,
            elsewhere: [entry.scope],
            deviceName: entry.device,
            omada: entry.omada,
          ),
      ]);

  @override
  ProjectGroup _unlisted(ProjectRef at) =>
      ProjectGroup(at.project, elsewhere: [at], deviceName: at.device);

  @override
  ProjectRef? _placeOf(ProjectRef at) =>
      apart.any((group) => group.holds(at)) ? at : null;
}

final projectListingProvider = Provider<ProjectListing>((ref) {
  final named = ref.watch(projectListProvider).value ?? const <String>[];
  return ProjectListing(
    named: named,
    remotes: ref.watch(remoteEntriesProvider),
    combined: ref.watch(
      appSettingsProvider.select((s) => s.combinedProjectView),
    ),
    omada: {
      for (final name in everyProject(named))
        if (ref.watch(omadaOnProvider(name))) name,
    },
  );
});

final shownProjectProvider = Provider<ProjectGroup>(
  (ref) => ref
      .watch(projectListingProvider)
      .groupOf(ref.watch(selectedProjectProvider)),
);

/// Whether a paired device has an up copy of the shown project: the only
/// reason a new chat has a device to pick between.
final shownElsewhereUpProvider = Provider<bool>((ref) {
  final group = ref.watch(shownProjectProvider);
  final peers = ref.watch(syncPeersProvider);
  return group.elsewhere.any(
    (at) => peers[at.device]?.status == PeerStatus.online,
  );
});

/// Moves the selection to where [ProjectListing.placeOf] says, as either
/// changes, and to this device's default once a paired device's project is no
/// longer there to open. One never listed is left: it can be picked before its
/// device has said it made it. The chat on screen stays: it is never one of
/// that project's, which being read would keep there. Listened to in `main`,
/// since a provider only read hears nothing.
final placeSelectedProjectProvider = Provider<void>((ref) {
  void select(ProjectRef place) {
    if (place != ref.read(selectedProjectProvider)) {
      ref.read(selectedProjectProvider.notifier).select(place);
    }
  }

  // Heard as it is set, so nothing drawn from the selection sees it unplaced.
  ref.listen(
    selectedProjectProvider,
    (_, at) => select(ref.read(projectListingProvider).placeOf(at) ?? at),
  );
  ref.listen(projectListingProvider, (was, now) {
    final at = ref.read(selectedProjectProvider);
    final gone = now.placeOf(at) == null && was?.placeOf(at) != null;
    select(gone ? localProject(null) : now.placeOf(at) ?? at);
  });
});
