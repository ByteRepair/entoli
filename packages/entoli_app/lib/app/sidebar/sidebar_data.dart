import "dart:async";

import "package:entoli_core/model/agent_backend.dart" show ChatActivity;
import "package:entoli_core/model/chat_repository.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/offline_project.dart" show isOfflineProject;
import "package:flutter/foundation.dart";

import "../../data/sync/paired_chats.dart" show RemoteChatEntry;
import "../project_groups.dart";
import "sidebar_chat.dart";
import "sidebar_project.dart";

/// The sidebar's data: one [SidebarChat] per chat, kept current from the
/// repository, the paired devices' chats and the backend's running turns and
/// activity.
///
/// The view holds a reference and reads it; only this class's own listeners
/// change it. A change replaces the affected item and notifies.
class SidebarData extends ChangeNotifier {
  SidebarData({
    required ChatRepository repository,
    required ValueListenable<Set<String>> busy,
    required ValueListenable<Map<String, ChatActivity>> activities,
    List<RemoteChatEntry> remotes = const [],
  }) : _repository = repository,
       _busy = busy,
       _activity = activities,
       _activitiesHere = activities.value {
    _remotes = remotes;
    _busyHere = busy.value;
    _mergeRemotes();
    _subscription = repository.changes.listen(_onRepoEvent);
    busy.addListener(_syncInputs);
    activities.addListener(_syncInputs);
    unawaited(_load());
  }

  final ChatRepository _repository;
  final ValueListenable<Set<String>> _busy;
  final ValueListenable<Map<String, ChatActivity>> _activity;
  late final StreamSubscription<RepoEvent> _subscription;

  final Map<String, SidebarChat> _chats = {};
  final List<RepoEvent> _pending = [];

  /// Chats that finished work since they were last opened: the view model's
  /// own mark, since the backend forgets a completed task the moment it is.
  final Set<String> _done = {};

  List<RemoteChatEntry> _remotes = const [];
  Set<String> _busyHere = const {};
  Map<String, ChatActivity> _activitiesHere = const {};
  String? _opened;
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
  void setRemotes(List<RemoteChatEntry> remotes) {
    if (_disposed) return;
    _remotes = remotes;
    _mergeRemotes();
    notifyListeners();
  }

  /// The chat on screen: its finished mark is seen, and one that finishes
  /// while on screen does not earn one.
  void opened(String? id) {
    if (_disposed) return;
    _opened = id;
    if (id == null || !_done.remove(id)) return;
    final chat = _chats[id];
    if (chat != null) {
      _chats[id] = chat.copyWith(meta: chat.meta.copyWith(done: false));
    }
    notifyListeners();
  }

  Future<void> _load() async {
    if (_loading) return;
    _loading = true;
    try {
      final local = await _repository.listChats();
      if (_disposed) return;
      for (final state in local) {
        final existing = _chats[state.id];
        if (existing != null && !existing.isLocal) continue;
        _chats[state.id] = existing == null
            ? _local(state)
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
    _done.removeWhere((id) => !_chats.containsKey(id));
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
        _chats[state.id] = old == null ? _local(state) : _withState(old, state);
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
        _done.remove(chatId);
        return true;
      case ProjectsChanged(:final deleted):
        if (deleted.isEmpty) return false;
        final before = _chats.length;
        _chats.removeWhere(
          (_, chat) => chat.isLocal && deleted.contains(chat.state.id),
        );
        _done.removeAll(deleted);
        return _chats.length != before;
      case Appended() || MetaChanged() || CardStatesChanged():
        return false;
      case ProjectSettingsChanged():
        return false;
    }
  }

  /// Apply the latest busy set and activity: refresh the rows they changed,
  /// and record completion even for a chat the first load has not listed yet.
  void _syncInputs() {
    if (_disposed) return;
    final busy = _busy.value;
    final activity = _activity.value;
    final wasBusy = _busyHere;
    final wasActivity = _activitiesHere;
    final changed = <String>{
      ...busy.difference(wasBusy),
      ...wasBusy.difference(busy),
      for (final id in {...wasActivity.keys, ...activity.keys})
        if (wasActivity[id] != activity[id]) id,
    };
    _busyHere = busy;
    _activitiesHere = activity;
    var touched = false;
    for (final id in changed) {
      final chat = _chats[id];
      if (chat != null) {
        if (_refresh(chat)) touched = true;
      } else {
        _settleDone(
          id,
          running: _activeIn(busy, activity, id),
          wasRunning: _activeIn(wasBusy, wasActivity, id),
        );
      }
    }
    if (touched) notifyListeners();
  }

  /// Whether [id] has any work running in [busy] and [activity].
  bool _activeIn(
    Set<String> busy,
    Map<String, ChatActivity> activity,
    String id,
  ) {
    final here = activity[id];
    return busy.contains(id) || (here != null && !here.isIdle);
  }

  /// What [id] is doing, from the busy set and the backend's activity.
  ({bool running, bool waiting, int background}) _runtime(String id) {
    final activity = _activitiesHere[id];
    return (
      running: _activeIn(_busyHere, _activitiesHere, id),
      waiting: activity?.waiting ?? false,
      background: activity?.background ?? 0,
    );
  }

  /// Rebuild [chat]'s runtime facts from the busy set and the backend's
  /// activity, marking it done when its last piece of work finishes.
  bool _refresh(SidebarChat chat) {
    if (chat.origin == SidebarOrigin.mirrored) return false;
    final id = chat.state.id;
    final runtime = _runtime(id);
    _settleDone(id, running: runtime.running, wasRunning: chat.meta.running);
    final done = _done.contains(id);
    final meta = chat.meta;
    if (meta.running == runtime.running &&
        meta.waiting == runtime.waiting &&
        meta.background == runtime.background &&
        meta.done == done) {
      return false;
    }
    _chats[id] = chat.copyWith(
      meta: meta.copyWith(
        running: runtime.running,
        waiting: runtime.waiting,
        background: runtime.background,
        done: done,
      ),
    );
    return true;
  }

  /// A chat that stopped working while not on screen is marked done; one that
  /// starts again loses the mark.
  void _settleDone(
    String id, {
    required bool running,
    required bool wasRunning,
  }) {
    if (running) {
      _done.remove(id);
    } else if (wasRunning && _opened != id) {
      _done.add(id);
    }
  }

  void _mergeRemotes() {
    final ids = {for (final entry in _remotes) entry.chatId};
    _chats.removeWhere((id, chat) {
      if (chat.isLocal || ids.contains(id)) return false;
      _done.remove(id);
      return true;
    });
    for (final entry in _remotes) {
      final origin = entry.local ? SidebarOrigin.copy : SidebarOrigin.mirrored;
      final runtime = entry.local ? _runtime(entry.chatId) : null;
      final running = runtime?.running ?? (entry.running && entry.online);
      if (runtime != null) {
        final old = _chats[entry.chatId];
        _settleDone(
          entry.chatId,
          running: running,
          // A turn running on the home device is not one that finished here.
          wasRunning:
              old != null &&
              old.origin != SidebarOrigin.mirrored &&
              old.meta.running,
        );
      } else {
        _done.remove(entry.chatId);
      }
      _chats[entry.chatId] = SidebarChat(
        state: entry.state,
        origin: origin,
        deviceId: entry.deviceId,
        meta: SidebarChatMeta.of(
          entry.state,
          origin: origin,
          running: running,
          waiting: runtime?.waiting ?? false,
          background: runtime?.background ?? 0,
          keptOffline: entry.kept,
          mutable: entry.usable,
          offline: !entry.usable,
          openable: entry.openable,
          done: _done.contains(entry.chatId),
        ),
      );
    }
  }

  SidebarChat _local(ChatState state) {
    final runtime = _runtime(state.id);
    return SidebarChat.local(
      state,
      running: runtime.running,
      waiting: runtime.waiting,
      background: runtime.background,
      done: _done.contains(state.id),
    );
  }

  SidebarChat _withState(SidebarChat chat, ChatState state) => chat.copyWith(
    state: state,
    meta: chat.meta.copyWith(state: state),
  );

  @override
  void dispose() {
    _disposed = true;
    unawaited(_subscription.cancel());
    _busy.removeListener(_syncInputs);
    _activity.removeListener(_syncInputs);
    super.dispose();
  }
}
