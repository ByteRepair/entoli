import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../providers.dart";
import "sidebar_data.dart";

/// The sidebar's data, built once and fed by the repository, the hub's paired
/// chats and the backend's running turns. The view takes a reference and
/// reads it; no caller invalidates it.
final sidebarDataProvider = Provider<SidebarData>((ref) {
  final data = SidebarData(
    repository: ref.watch(chatRepositoryProvider),
    busy: ref.watch(busyChatsProvider),
    remotes: ref.read(remoteChatsProvider),
  );
  ref.onDispose(data.dispose);
  ref.listen(remoteChatsProvider, (_, remotes) => data.setRemotes(remotes));
  return data;
});
