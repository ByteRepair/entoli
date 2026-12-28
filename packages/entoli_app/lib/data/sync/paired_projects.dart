import "dart:async";

import "package:flutter/foundation.dart";

import "package:entoli_core/model/app_data.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/project.dart"
    show ProjectRef, everyProject, isProjectName;
import "package:entoli_core/model/project_settings.dart";
import "package:entoli_core/model/prompt_library.dart";
import "package:entoli_core/model/settings/address.dart";
import "package:entoli_core/model/settings/origin.dart";
import "package:entoli_core/model/settings/settings_repo.dart";
import "package:entoli_core/model/sync/protocol.dart";

import "follows.dart";
import "offline_chats.dart";
import "peers.dart";
import "remote_turns.dart";
import "sync_feature.dart";
import "sync_host.dart";

/// A paired device's project as this device follows it: what the device sent
/// that is not a settings document. Its settings are the device's own
/// `projectSettings` document, kept in the store, so they outlast the
/// follow.
class RemoteProject {
  RemoteProject({PromptLibrary? library, this.sandboxed})
    : library = library ?? PromptLibrary.empty;

  final PromptLibrary library;

  /// Whether its device enforces the sandbox; null where the device did not
  /// say.
  final bool? sandboxed;

  RemoteProject copyWith({PromptLibrary? library, bool? sandboxed}) =>
      RemoteProject(
        library: library ?? this.library,
        sandboxed: sandboxed ?? this.sandboxed,
      );
}

/// A paired device's projects, both followed here and served for others.
class PairedProjects implements SyncFeature {
  PairedProjects(this._host, this._offline, this._data);

  final SyncHost _host;

  /// Where a kept chat's project is written while its device is away.
  final OfflineChats Function() _offline;

  /// The store a project's settings document lives in; null until the
  /// container has bound it.
  final AppData? Function() _data;

  /// Per device, the projects it named last, kept while it is away so one
  /// open is not taken for gone.
  final names = ValueNotifier<Map<String, List<String>>>(const {});

  late final _follows = Follows<ProjectRef>(
    (peer, project) =>
        unawaited(peer.send(SyncMessage.projectOpen(project: project.project))),
  );

  final _held = <ProjectRef, RemoteProject>{};
  final _updates = StreamController<ProjectRef>.broadcast();

  Stream<ProjectRef> get updates => _updates.stream;

  @override
  Future<void> handle(LivePeer peer, SyncMessage message) async {
    switch (message) {
      case final SyncProjectOpen open:
        await _serveOpen(peer, open);
      case final SyncProjectClose close:
        _serveClose(peer, close);
      case final SyncProjectCreate create:
        await _serveCreate(peer, create);
      case final SyncProjectDelete delete:
        await _serveDelete(peer, delete);
      case final SyncProjectSnapshot snapshot:
        _onSnapshot(peer, snapshot);
      case final SyncProjectPrompts prompts:
        _onPrompts(peer, prompts);
      default:
        throw ArgumentError.value(message, "message", "not a project's");
    }
  }

  // ------------------------------------------------- the following device

  /// [project] as its device last said, or as it is kept here while that
  /// device is away; null until either.
  RemoteProject? of(ProjectRef project) {
    if (_held[project] case final held?) return held;
    final device = project.device!;
    if (_host.peers.hasLive(device)) return null;
    // Kept here while its device is away: its settings are the copy's own,
    // which the project's page reads where a chat of it is kept.
    return _offline().settingsOf(project) == null ? null : RemoteProject();
  }

  /// Read from now until [unfollow]; a device away now is asked when it is
  /// back.
  void follow(ProjectRef project) =>
      _follows.follow(project, _host.peers[project.device!]);

  /// Not cached past being shown: what was read goes with the follow.
  void unfollow(ProjectRef project) {
    _follows.unfollow(project);
    _held.remove(project);
    unawaited(
      _host.peers[project.device!]?.send(
        SyncMessage.projectClose(project: project.project),
      ),
    );
  }

  /// Whether [settings] landed; a follower has the document first.
  Future<bool> write(ProjectRef project, ProjectSettings settings) async {
    if (!_host.peers.hasLive(project.device!) &&
        await _offline().writeSettings(project, settings)) {
      _updates.add(project);
      return true;
    }
    final data = _data();
    if (data == null) return false;
    final refused = await SettingsRepo(data).writeAll(
      settings.doc,
      SettingAddress.project(
        SettingsOrigin.device(project.device!),
        project: project.project,
      ),
    );
    if (refused != null) {
      logFailure(
        "sync",
        "${project.project}'s settings would not change: $refused",
      );
    }
    return refused == null;
  }

  /// Whether [name] was made, with [settings] where given; its listing has
  /// arrived by then.
  Future<bool> create(
    String deviceId,
    String name, {
    ProjectSettings? settings,
  }) => _asked(
    deviceId,
    name,
    (id) => SyncMessage.projectCreate(
      requestId: id,
      name: name,
      settings: settings,
    ),
  );

  Future<bool> delete(String deviceId, String name) => _asked(
    deviceId,
    name,
    (id) => SyncMessage.projectDelete(requestId: id, name: name),
  );

  Future<bool> _asked(
    String deviceId,
    String about,
    SyncMessage Function(String requestId) request,
  ) async =>
      (await _host.requests.reply(_host.peers[deviceId], about, request))?.ok ??
      false;

  /// [peer] named its projects; a reconnect re-reads what is open, and a
  /// project gone at home goes here too.
  void onListed(
    LivePeer peer,
    List<String> projects, {
    required bool reconnect,
  }) {
    names.value = {...names.value, peer.deviceId: projects};
    final every = everyProject(projects);
    for (final followed in [..._follows.all]) {
      if (followed.device != peer.deviceId) continue;
      if (!every.contains(followed.project)) {
        if (_held.remove(followed) != null) _updates.add(followed);
      }
    }
    if (reconnect) {
      _follows.reopen(
        peer,
        (followed) =>
            followed.device == peer.deviceId &&
            every.contains(followed.project),
      );
    }
  }

  void _onSnapshot(LivePeer peer, SyncProjectSnapshot snapshot) {
    final ProjectRef ref = (device: peer.deviceId, project: snapshot.project);
    if (!_follows.contains(ref)) return;
    _held[ref] = RemoteProject(
      library: _held[ref]?.library,
      sandboxed: snapshot.sandboxed,
    );
    _updates.add(ref);
  }

  void _onPrompts(LivePeer peer, SyncProjectPrompts prompts) {
    final ProjectRef ref = (device: peer.deviceId, project: prompts.project);
    final held = _held[ref];
    if (held == null || !_follows.contains(ref)) return;
    _held[ref] = held.copyWith(
      library: PromptLibrary(prompts.documents.map(PromptDocument.fromJson)),
    );
    _updates.add(ref);
  }

  void forget(String deviceId) =>
      names.value = {...names.value}..remove(deviceId);

  // ------------------------------------------------------- the home device

  void publishSettings(String? project) => _publish(project, prompts: false);

  void publishPrompts(String? project) => _publish(project, settings: false);

  void _publish(String? project, {bool settings = true, bool prompts = true}) {
    for (final peer in _host.peers.live) {
      if (peer.projectSubscriptions.contains(project)) {
        unawaited(_send(peer, project, settings: settings, prompts: prompts));
      }
    }
  }

  Future<void> _serveOpen(LivePeer peer, SyncProjectOpen open) async {
    if (!await _host.isProject(open.project)) return;
    peer.projectSubscriptions.add(open.project);
    _host.peers.refreshServed();
    await _send(peer, open.project);
  }

  void _serveClose(LivePeer peer, SyncProjectClose close) {
    peer.projectSubscriptions.remove(close.project);
    _host.peers.refreshServed();
  }

  Future<void> _serveCreate(LivePeer peer, SyncProjectCreate create) =>
      _answer(peer, create.requestId, "create ${create.name}", (turns) async {
        final name = create.name;
        if (!isProjectName(name) || await _host.isProject(name)) return false;
        await turns.createProject(name);
        if (create.settings case final settings?) {
          await turns.writeProject(name, settings);
        }
        // Listed before it is answered, so the asker can select it.
        await _host.listing.announce();
        return true;
      });

  Future<void> _serveDelete(LivePeer peer, SyncProjectDelete delete) =>
      _answer(peer, delete.requestId, "delete ${delete.name}", (turns) async {
        final name = delete.name;
        if (!isProjectName(name) || !await _host.isProject(name)) return false;
        await turns.deleteProject(name);
        await _host.listing.announce();
        return true;
      });

  /// Run [act] and tell [peer] whether it went through, behind the project
  /// sends, so a follower gets the snapshot first.
  Future<void> _answer(
    LivePeer peer,
    String requestId,
    String what,
    Future<bool> Function(RemoteTurns turns) act,
  ) async {
    var ok = false;
    if (_host.turns case final turns?) {
      try {
        ok = await act(turns);
      } catch (e) {
        logFailure("sync", "$what for ${peer.deviceId}", e);
      }
    }
    await _inOrder(
      peer,
      () => peer.send(SyncMessage.reply(requestId: requestId, ok: ok)),
    );
  }

  /// Per peer, the last project send.
  final _sends = Expando<Future<void>>();

  Future<void> _inOrder(LivePeer peer, Future<void> Function() send) =>
      _sends[peer] = (_sends[peer] ?? Future.value())
          .catchError((Object _) {})
          .then((_) => send());

  /// [peer] is told what this device holds of [project]'s settings document.
  Future<void> _shareProject(LivePeer peer, String? project) =>
      _host.shareSettings?.call(
        peer.deviceId,
        SettingAddress.project(SettingsOrigin.here, project: project),
      ) ??
      Future.value();

  Future<void> _send(
    LivePeer peer,
    String? project, {
    bool settings = true,
    bool prompts = true,
  }) => _inOrder(peer, () async {
    final turns = _host.turns;
    if (turns == null) return;
    if (settings) {
      await _shareProject(peer, project);
      await peer.send(
        SyncMessage.projectSnapshot(
          project: project,
          sandboxed: turns.sandboxed,
        ),
      );
    }
    if (prompts) {
      await peer.send(
        SyncMessage.projectPrompts(
          project: project,
          documents: [for (final d in turns.library(project).all) d.toJson()],
        ),
      );
    }
  });

  void dispose() => _follows.clear();
}
