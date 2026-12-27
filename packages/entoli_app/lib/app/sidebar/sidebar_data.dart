import "dart:async";

import "package:entoli_core/model/chat_repository.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/offline_project.dart" show isOfflineProject;
import "package:flutter/foundation.dart";

import "../../data/sync/paired_chats.dart" show RemoteChatEntry;
import "../project_groups.dart";
import "sidebar_chat.dart";
import "sidebar_project.dart";
import "sidebar_sources.dart";

/// The sidebar's data: one [SidebarChat] per chat, kept current from the
/// repository, the paired devices' chats and the backend's running turns.
///
/// The view holds a reference and reads it; only the sources this class listens
/// to change it. A change replaces the affected item and notifies.
class SidebarData extends ChangeNotifier {
  SidebarData({
    required LocalChatsSource local,
    required PairedChatsSource remotes,
    required BusyChatsSource busy,
  }) : _local = local,
       _remotesSource = remotes,
       _busy = busy {
    _remotes = remotes.value;
    _busyHere = busy.value;
    _mergeRemotes();
    _subscription = local.changes.listen(_onRepoEvent);
    remotes.addListener(_onRemotes);
    busy.addListener(_onBusy);
    unawaited(_load());
  }

  final LocalChatsSource _local;
  final PairedChatsSource _remotesSource;
  final BusyChatsSource _busy;
  late final StreamSubscription<RepoEvent> _subscription;

  final Map<String, SidebarChat> _chats = {};
  final List<RepoEvent> _pending = [];

  List<RemoteChatEntry> _remotes = const [];
  Set<String> _busyHere = const {};
  Object? _error;
  bool _ready = false;
  bool _loading = false;
  bool _disposed = false;

  /// Whether the local list has been read (or failed).
  bool get ready => _ready;

  /// Why the local list could not be read, until a later read succeeds.
  Object? get error => _error;

  /// The chats either side lists: not expired, and a mirrored one only while
  /// it is openable or is the one being read.
  Iterable<SidebarChat> visible({String? reading}) => [
    for (final chat in _chats.values)
      if (!chat.state.isExpired() &&
          (chat.meta.openable || chat.state.id == reading))
        chat,
  ];

  /// [group]'s chats, newest data included. [reading] is the chat on screen: a
  /// mirrored one whose device is away stays listed while it is open.
  SidebarProject project(ProjectGroup group, {String? reading}) =>
      SidebarProject(group, [
        for (final chat in visible(reading: reading))
          if (chat.belongsTo(group)) chat,
      ]);

  /// A paired device's chat changed, was added or went.
  void _onRemotes() {
    if (_disposed) return;
    _remotes = _remotesSource.value;
    _mergeRemotes();
    notifyListeners();
  }

  Future<void> _load() async {
    if (_loading) return;
    _loading = true;
    try {
      final local = await _local.list();
      if (_disposed) return;
      for (final state in local) {
        final existing = _chats[state.id];
        if (existing != null && !existing.isLocal) continue;
        _chats[state.id] = existing == null
            ? _localChat(state)
            : _withState(existing, state);
      }
      _error = null;
    } catch (e) {
      if (_disposed) return;
      _error = e;
      logFailure("sidebar", "could not read the chats", e);
    } finally {
      _loading = false;
    }
    if (_disposed) return;
    _ready = true;
    for (final event in [..._pending]) {
      _applyRepoEvent(event);
    }
    _pending.clear();
    _mergeRemotes();
    notifyListeners();
  }

  static bool _relevant(RepoEvent event) => switch (event) {
    StateChanged() || Moved() || Deleted() || ProjectsChanged() => true,
    Appended() ||
    MetaChanged() ||
    CardStatesChanged() ||
    ProjectSettingsChanged() => false,
  };

  void _onRepoEvent(RepoEvent event) {
    if (_disposed || !_relevant(event)) return;
    if (_loading || !_ready) {
      _pending.add(event);
      return;
    }
    if (_error != null) {
      unawaited(_load());
      return;
    }
    if (_applyRepoEvent(event)) notifyListeners();
  }

  bool _applyRepoEvent(RepoEvent event) {
    switch (event) {
      case StateChanged(:final state):
        if (isOfflineProject(state.project)) return false;
        final old = _chats[state.id];
        if (old != null && !old.isLocal) return false;
        _chats[state.id] = old == null
            ? _localChat(state)
            : _withState(old, state);
        return true;
      case Moved(:final chatId, :final project):
        if (isOfflineProject(project)) return false;
        final old = _chats[chatId];
        if (old == null || !old.isLocal) return false;
        _chats[chatId] = _withState(old, old.state.copyWith(project: project));
        return true;
      case Deleted(:final chatId):
        if (!(_chats[chatId]?.isLocal ?? false)) return false;
        _chats.remove(chatId);
        return true;
      case ProjectsChanged(:final deleted):
        if (deleted.isEmpty) return false;
        final before = _chats.length;
        _chats.removeWhere(
          (_, chat) => chat.isLocal && deleted.contains(chat.state.id),
        );
        return _chats.length != before;
      case Appended() || MetaChanged() || CardStatesChanged():
        return false;
      case ProjectSettingsChanged():
        return false;
    }
  }

  void _onBusy() {
    if (_disposed) return;
    final next = _busy.value;
    final changed = {
      ...next.difference(_busyHere),
      ..._busyHere.difference(next),
    };
    _busyHere = next;
    var touched = false;
    for (final id in changed) {
      final chat = _chats[id];
      if (chat == null || chat.origin == SidebarOrigin.mirrored) continue;
      final running = next.contains(id);
      if (chat.meta.running == running) continue;
      _chats[id] = chat.copyWith(meta: chat.meta.withRunning(running));
      touched = true;
    }
    if (touched) notifyListeners();
  }

  void _mergeRemotes() {
    final ids = {for (final entry in _remotes) entry.chatId};
    _chats.removeWhere((id, chat) => !chat.isLocal && !ids.contains(id));
    for (final entry in _remotes) {
      final origin = entry.local ? SidebarOrigin.copy : SidebarOrigin.mirrored;
      _chats[entry.chatId] = SidebarChat(
        state: entry.state,
        origin: origin,
        deviceId: entry.deviceId,
        meta: SidebarChatMeta.of(
          entry.state,
          origin: origin,
          running: origin == SidebarOrigin.mirrored
              ? entry.running && entry.online
              : _busyHere.contains(entry.chatId),
          keptOffline: entry.kept,
          mutable: entry.usable,
          offline: !entry.usable,
          openable: entry.openable,
        ),
      );
    }
  }

  SidebarChat _localChat(ChatState state) =>
      SidebarChat.local(state, running: _busyHere.contains(state.id));

  SidebarChat _withState(SidebarChat chat, ChatState state) =>
      SidebarChat.local(state, running: chat.meta.running);

  @override
  void dispose() {
    _disposed = true;
    unawaited(_subscription.cancel());
    _remotesSource.removeListener(_onRemotes);
    _busy.removeListener(_onBusy);
    super.dispose();
  }
}
