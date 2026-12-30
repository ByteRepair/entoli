import "package:flutter/foundation.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../data/sync/paired_chats.dart" show RemoteChatEntry;
import "../../providers.dart";
import "../selection.dart";
import "sidebar_data.dart";
import "sidebar_sources.dart";

/// The sidebar's data, built once over the repository, the hub's paired chats,
/// the backend's running turns and activity, and the browser's open tabs. The
/// view takes a reference and reads it; no caller invalidates it.
final sidebarDataProvider = Provider<SidebarData>((ref) {
  // The hub's list is bridged into a notifier the model listens to: watching
  // the hub here would rebuild the model, and its state with it, on every
  // change.
  final paired = ValueNotifier<List<RemoteChatEntry>>(
    ref.read(remoteChatsProvider),
  );
  ref.listen(remoteChatsProvider, (_, remotes) => paired.value = remotes);
  final data = SidebarData(
    local: RepositoryLocalChatsSource(ref.watch(chatRepositoryProvider)),
    remotes: paired,
    busy: ref.watch(busyChatsProvider),
    browser: ref.watch(agentBrowserProvider).openTabs,
    activity: ref.watch(agentBackendProvider).chatActivities,
  );
  ref.onDispose(() {
    data.dispose();
    paired.dispose();
  });
  ref.listen(
    selectedChatIdProvider,
    (_, id) => data.opened(id),
    fireImmediately: true,
  );
  return data;
});
