import "package:flutter/foundation.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../data/sync/paired_chats.dart" show RemoteChatEntry;
import "../../providers.dart";
import "../selection.dart";
import "sidebar_data.dart";
import "sidebar_sources.dart";

/// The sidebar's data, built once over the repository, the hub's paired chats
/// and the backend's running turns and activity. The view takes a reference
/// and reads it; no caller invalidates it.
final sidebarDataProvider = Provider<SidebarData>((ref) {
  // The hub's list reaches the model through the source it is given, not by a
  // provider pushing into the model.
  final paired = ValueNotifier<List<RemoteChatEntry>>(
    ref.read(remoteChatsProvider),
  );
  ref.listen(remoteChatsProvider, (_, remotes) => paired.value = remotes);
  final data = SidebarData(
    local: RepositoryLocalChatsSource(ref.watch(chatRepositoryProvider)),
    remotes: ValuePairedChatsSource(paired),
    busy: ValueBusyChatsSource(ref.watch(busyChatsProvider)),
    activity: ValueActivityChatsSource(
      ref.watch(agentBackendProvider).chatActivities,
    ),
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
