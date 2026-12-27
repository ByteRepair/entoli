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
abstract interface class PairedChatsSource
    implements ValueListenable<List<RemoteChatEntry>> {}

/// The chats busy here: a turn running, or its browser tab open.
abstract interface class BusyChatsSource
    implements ValueListenable<Set<String>> {}

/// What each chat is doing here: the backend's activity.
abstract interface class ActivityChatsSource
    implements ValueListenable<Map<String, ChatActivity>> {}

class RepositoryLocalChatsSource implements LocalChatsSource {
  RepositoryLocalChatsSource(this._repository);

  final ChatRepository _repository;

  @override
  Future<List<ChatState>> list() => _repository.listChats();

  @override
  Stream<RepoEvent> get changes => _repository.changes;
}

class ValuePairedChatsSource implements PairedChatsSource {
  ValuePairedChatsSource(this._value);

  final ValueListenable<List<RemoteChatEntry>> _value;

  @override
  List<RemoteChatEntry> get value => _value.value;

  @override
  void addListener(VoidCallback listener) => _value.addListener(listener);

  @override
  void removeListener(VoidCallback listener) => _value.removeListener(listener);
}

class ValueBusyChatsSource implements BusyChatsSource {
  ValueBusyChatsSource(this._value);

  final ValueListenable<Set<String>> _value;

  @override
  Set<String> get value => _value.value;

  @override
  void addListener(VoidCallback listener) => _value.addListener(listener);

  @override
  void removeListener(VoidCallback listener) => _value.removeListener(listener);
}

class ValueActivityChatsSource implements ActivityChatsSource {
  ValueActivityChatsSource(this._value);

  final ValueListenable<Map<String, ChatActivity>> _value;

  @override
  Map<String, ChatActivity> get value => _value.value;

  @override
  void addListener(VoidCallback listener) => _value.addListener(listener);

  @override
  void removeListener(VoidCallback listener) => _value.removeListener(listener);
}
