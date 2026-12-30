import "dart:async";

import "package:entoli_core/model/agent_backend.dart" show ChatActivity;
import "package:entoli_core/model/chat_repository.dart";
import "package:entoli_core/model/models.dart";
import "package:flutter/foundation.dart";

import "../../data/sync/paired_chats.dart" show RemoteChatEntry;

/// Where the sidebar's local chats come from: the store's list, then every
/// change it writes as it happens.
abstract interface class LocalChatsSource {
  Future<List<ChatState>> list();

  Stream<RepoEvent> get changes;
}

/// The chats paired devices list: their state, whether they are online, and
/// whether a copy is kept here.
typedef PairedChatsSource = ValueListenable<List<RemoteChatEntry>>;

/// The chats busy here: a turn running, or its browser tab open.
typedef BusyChatsSource = ValueListenable<Set<String>>;

/// The chats with a browser tab open here.
typedef BrowserChatsSource = ValueListenable<Set<String>>;

/// What each chat is doing here: the backend's activity.
typedef ActivityChatsSource = ValueListenable<Map<String, ChatActivity>>;

class RepositoryLocalChatsSource implements LocalChatsSource {
  RepositoryLocalChatsSource(this._repository);

  final ChatRepository _repository;

  @override
  Future<List<ChatState>> list() => _repository.listChats();

  @override
  Stream<RepoEvent> get changes => _repository.changes;
}
