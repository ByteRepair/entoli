import "package:entoli_core/model/chat_search.dart";
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/project.dart";

import "project_groups.dart";
import "sidebar/sidebar_chat.dart";

List<SidebarChat> chatsByRecency(Iterable<SidebarChat> chats) =>
    chats.toList()..sort((a, b) {
      final byRunning = (b.meta.running ? 1 : 0) - (a.meta.running ? 1 : 0);
      return byRunning != 0 ? byRunning : b.updatedAt.compareTo(a.updatedAt);
    });

/// The default project and the built-ins sit above the rule, the user's
/// below it.
bool isUserProject(String? project) =>
    project != null && isProjectName(project);

({
  bool searching,
  List<ProjectGroup> projects,
  List<ProjectGroup> mine,
  List<ProjectGroup> devices,
  List<SidebarChat> chats,
})
paletteListing({
  required Translations tr,
  required ProjectListing listing,
  required List<SidebarChat> chats,
  required String query,
}) {
  final needle = searchNeedle(query);
  final groups = listing.groups;
  final found = chatsByRecency([
    for (final chat in chats)
      if (titleMatches(chat.state, needle)) chat,
  ]);
  if (needle.isEmpty) {
    return (
      searching: false,
      projects: [...groups.where((g) => !isUserProject(g.name))],
      mine: [...groups.where((g) => isUserProject(g.name))],
      devices: listing.apart,
      chats: found,
    );
  }
  return (
    searching: true,
    projects: [
      for (final g in groups)
        if (projectName(tr, g.name).toLowerCase().contains(needle)) g,
    ],
    mine: const [],
    devices: [
      for (final g in listing.apart)
        if (g.label(tr).toLowerCase().contains(needle)) g,
    ],
    chats: found,
  );
}
