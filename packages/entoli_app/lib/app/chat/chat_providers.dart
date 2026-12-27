import "dart:async";

import "package:entoli_core/model/chat_repository.dart" show Deleted;
import "package:entoli_core/model/room/room_state.dart";
import "package:entoli_core/model/room/sub_agent_rooms.dart";
import "package:entoli_core/model/sub_agents.dart" show ChatSubAgents;
import "package:entoli_core/transcript/translation.dart";
import "package:flutter/foundation.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_riverpod/misc.dart"
    show ProviderFamily, ProviderListenable;

import "../../core/l10n/translation.dart";
import "../../data/sync/sync_hub.dart" show RemoteChatEntry, TransferDirection;
import "../../providers.dart";
import "../hosted_chat.dart" show HostedChat;
import "../open_chats.dart" show openChatsProvider;
import "chat_model.dart";
import "chat_source.dart";
import "local_chat_host.dart";
import "local_chat_source.dart";
import "mirror_chat_driver.dart";
import "mirror_chat_source.dart";

/// The hub's entry for one chat, or null for this device's own.
final remoteEntryProvider = Provider.family<RemoteChatEntry?, String>(
  (ref, id) => ref.watch(
    remoteChatsProvider.select(
      (chats) => chats.where((chat) => chat.chatId == id).firstOrNull,
    ),
  ),
);

/// A chat that runs here: the host with its room, kept alive by [OpenChats]
/// while anything is working. The model over its source is built beside it.
final localChatHostProvider = Provider.autoDispose
    .family<LocalChatHost, String>((ref, chatId) {
      final source = LocalChatSource();
      final host = LocalChatHost(
        ref,
        chatId,
        source,
        subAgents: () => ref.read(chatSubAgentsProvider(chatId)),
        report: (to, report) =>
            ref.read(subAgentRoomsProvider).report(to, report),
      );
      final open = ref.read(openChatsProvider)
        ..hold(chatId, keepAlive: ref.keepAlive, working: () => host.working);
      final deleted = ref.read(chatRepositoryProvider).changes.listen((event) {
        if (event is Deleted && event.chatId == chatId) host.reset();
      });
      ref.listen(contextWindowProvider((chatId: chatId, participant: null)), (
        previous,
        next,
      ) {
        final (before, now) = (previous?.value, next.value);
        if (before != null && now != null && now < before) host.windowShrunk();
      });
      ref.onDispose(() {
        open.dropped(chatId);
        deleted.cancel();
        host.dispose();
      });
      return host;
    });

/// The one way to the local host from outside this file.
ProviderListenable<HostedChat> hostedChatOf(String id) =>
    localChatHostProvider(id);

/// The commands of a chat mirrored from a paired device.
final mirrorChatDriverProvider = Provider.autoDispose
    .family<MirrorChatDriver, String>(
      (ref, chatId) => MirrorChatDriver(ref, chatId),
    );

/// Keeps this provider alive as long as [OpenChats] holds the chat: only a
/// chat that runs here, since a mirror follows while something watches it.
void _keepLocal(Ref ref, String chatId) {
  final entry = ref.read(remoteEntryProvider(chatId));
  if (entry != null && !entry.local) return;
  final open = ref.read(openChatsProvider);
  final token = open.hold(
    chatId,
    keepAlive: ref.keepAlive,
    working: () => ref.read(localChatHostProvider(chatId)).working,
  );
  ref.onDispose(() => open.dropped(token));
}

/// The [ChatModel] of a chat that runs here, over the local room's source.
final localChatModelProvider = Provider.autoDispose.family<ChatModel, String>((
  ref,
  chatId,
) {
  _keepLocal(ref, chatId);
  final facts = _watchFacts(ref, chatId);
  final host = ref.watch(localChatHostProvider(chatId));
  final model = ChatModel(
    source: host.source,
    facts: ValueChatFactsSource(facts),
  );
  ref.onDispose(() {
    model.dispose();
    facts.dispose();
  });
  return model;
});

/// What a mirrored chat's view is built from: the hub's mirror of it.
final mirrorChatSourceProvider = Provider.autoDispose
    .family<ChatSource, String>((ref, chatId) {
      final hub = ref.watch(syncHubProvider);
      return MirrorChatSource(
        hub,
        chatId,
        offline: () =>
            ref.read(translationProvider).chat.offlineShowingWhatThisDevice,
      );
    });

/// The [ChatModel] of a chat mirrored from a paired device, over what the hub
/// has of it.
final mirrorChatModelProvider = Provider.autoDispose.family<ChatModel, String>((
  ref,
  chatId,
) {
  final facts = _watchFacts(ref, chatId);
  final model = ChatModel(
    source: ref.watch(mirrorChatSourceProvider(chatId)),
    facts: ValueChatFactsSource(facts),
  );
  ref.onDispose(() {
    model.dispose();
    facts.dispose();
  });
  return model;
});

/// One chat's [ChatModel], over the source its home device gives it: the
/// local room for a chat that runs here, the hub for one mirrored from a
/// paired device.
final chatModelProvider = Provider.autoDispose.family<ChatModel, String>((
  ref,
  chatId,
) {
  final place = ref.watch(
    remoteEntryProvider(chatId).select(
      (entry) =>
          entry == null ? null : (device: entry.deviceId, copied: entry.local),
    ),
  );
  return place == null || place.copied
      ? ref.watch(localChatModelProvider(chatId))
      : ref.watch(mirrorChatModelProvider(chatId));
});

/// The facts a chat's model reads, kept current from the hub's entries and
/// the copy progress.
ValueNotifier<ChatFacts> _watchFacts(Ref ref, String chatId) {
  final facts = ValueNotifier<ChatFacts>(_factsOf(ref, chatId));
  void update() => facts.value = _factsOf(ref, chatId);
  ref.listen(remoteEntryProvider(chatId), (_, _) => update());
  ref.listen(copyProgressProvider, (_, _) => update());
  ref.listen(mirrorLoadsProvider, (_, _) => update());
  return facts;
}

ChatFacts _factsOf(Ref ref, String chatId) {
  final entry = ref.read(remoteEntryProvider(chatId));
  final progress =
      ref.read(copyProgressProvider)[chatId] ??
      switch (ref.read(mirrorLoadsProvider)[chatId]) {
        final percent? => (
          direction: TransferDirection.download,
          percent: percent,
        ),
        null => null,
      };
  return ChatFacts(
    runsOn: entry == null || entry.local ? null : entry.deviceId,
    homeName: entry?.deviceName,
    online: entry?.online ?? false,
    kept: entry?.kept ?? false,
    copied: entry?.local ?? false,
    progress: progress,
  );
}

/// A chat's snapshot as Riverpod sees it: [ChatModel] owns the state, and
/// this republishes it for the pages and providers that read one.
class ChatModelNotifier extends Notifier<ChatModelState> {
  ChatModelNotifier(this.chatId);

  final String chatId;

  @override
  ChatModelState build() {
    _keepLocal(ref, chatId);
    final model = ref.watch(chatModelProvider(chatId));
    void changed() => state = model.state;

    model.addListener(changed);
    ref.onDispose(() => model.removeListener(changed));
    return model.state;
  }
}

final chatModelStateProvider = NotifierProvider.autoDispose
    .family<ChatModelNotifier, ChatModelState, String>(ChatModelNotifier.new);

/// A chat's conversation view, from whichever model it has.
class ChatModelView extends Notifier<ChatViewState> {
  ChatModelView(this.chatId);

  final String chatId;

  @override
  ChatViewState build() {
    _keepLocal(ref, chatId);
    final model = ref.watch(chatModelProvider(chatId));
    void changed() => state = model.state.view;
    model.addListener(changed);
    ref.onDispose(() => model.removeListener(changed));
    return model.state.view;
  }
}

final chatModelViewProvider = NotifierProvider.autoDispose
    .family<ChatModelView, ChatViewState, String>(ChatModelView.new);

/// Every sub-agent's room, kept while its chat is: a deleted chat's go with
/// it.
final Provider<SubAgentRooms> subAgentRoomsProvider = Provider<SubAgentRooms>((
  ref,
) {
  final repo = ref.watch(chatRepositoryProvider);
  // Built, a chat's room loads and hears the inbox; the open chats keep it
  // while the turn a report wakes runs.
  final rooms = SubAgentRooms(
    repo,
    openChat: (id) => ref.read(localChatHostProvider(id)),
    maxInBackground: ref.watch(agentBackendProvider).subAgentsAtOnce,
  );
  final deleted = repo.changes.listen(rooms.hear);
  ref.onDispose(deleted.cancel);
  return rooms;
});

/// A chat's sub-agents at work, which its room lists and its Stop reaches.
final ProviderFamily<ChatSubAgents, String> chatSubAgentsProvider =
    Provider.family<ChatSubAgents, String>(
      (ref, chatId) => ref.watch(subAgentRoomsProvider).of(chatId),
    );

/// Stop whatever turns are running the way the app going away stops them:
/// **interrupted rather than aborted**. See "Carrying on an interrupted turn"
/// for why, and for what this does not reach.
Future<void> interruptLiveTurns(ProviderContainer container) => container
    .read(subAgentRoomsProvider)
    .leave(
      () => Future.wait<void>([
        for (final id
            in container.read(agentBackendProvider).runningTurns.value)
          if (container.exists(localChatHostProvider(id)))
            container.read(hostedChatOf(id)).interrupt(),
      ]),
    );
