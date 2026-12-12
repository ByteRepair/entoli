import "dart:async";

import "package:flutter/foundation.dart";

import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/project.dart"
    show ProjectRef, everyProject, isProjectName;
import "package:entoli_core/model/project_settings.dart";
import "package:entoli_core/model/prompt_library.dart";
import "package:entoli_core/model/sync/protocol.dart";

import "follows.dart";
import "offline_chats.dart";
import "peers.dart";
import "remote_turns.dart";
import "sync_feature.dart";
import "sync_host.dart";

/// A paired device's project, while something here is showing it: its
/// settings, the app settings they inherit from, and its skills and agents.
/// RAM-only like a mirror, and only while followed.
class RemoteProject {
  RemoteProject(
    this.settings,
    this.app, {
    PromptLibrary? library,
    this.sandboxed,
  }) : library = library ?? PromptLibrary.empty;

  final ProjectSettings settings;
  final AppSettings app;
  final PromptLibrary library;

  /// Whether its device enforces the sandbox; null where the device did not
  /// say.
  final bool? sandboxed;

  RemoteProject copyWith({
    ProjectSettings? settings,
    AppSettings? app,
    PromptLibrary? library,
    bool? sandboxed,
  }) => RemoteProject(
    settings ?? this.settings,
    app ?? this.app,
    library: library ?? this.library,
    sandboxed: sandboxed ?? this.sandboxed,
  );
}

/// A paired device's projects, both ends: following one and writing its
/// settings, and this device answering for its own.
class PairedProjects implements SyncFeature {
  PairedProjects(this._host, this._offline);

  final SyncHost _host;

  /// Where a kept chat's project is written while its device is away.
  final OfflineChats Function() _offline;

  /// Per paired device, the projects it named last: its own, the default and
  /// the built-ins being on every device. Kept while it is away, so that one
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
      case final SyncProjectWrite write:
        await _serveWrite(peer, write);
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
    if (_kept(project) case final settings?) {
      return RemoteProject(settings, _host.turns?.appSettings ?? AppSettings());
    }
    return _held[project];
  }

  ProjectSettings? _kept(ProjectRef project) =>
      _host.peers.hasLive(project.device!)
      ? null
      : _offline().settingsOf(project);

  /// Read from now until [unfollow]. A device away now is asked when it is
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

  /// Whether [settings] landed. A follower has the snapshot of them first.
  Future<bool> write(ProjectRef project, ProjectSettings settings) async {
    if (!_host.peers.hasLive(project.device!) &&
        await _offline().writeSettings(project, settings)) {
      _updates.add(project);
      return true;
    }
    return _asked(
      project.device!,
      "${project.project}",
      (id) => SyncMessage.projectWrite(
        requestId: id,
        project: project.project,
        settings: settings,
      ),
    );
  }

  /// Whether [name] was made, with [settings] where given. Its listing has
  /// arrived by the time this answers.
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

  /// [peer] named its projects. A reconnect reads what is open again rather
  /// than trusting what it last had; a project gone at home goes here too.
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
      snapshot.settings,
      snapshot.app,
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

  /// [deviceId] was unpaired.
  void forget(String deviceId) =>
      names.value = {...names.value}..remove(deviceId);

  // ------------------------------------------------------- the home device

  /// Tell whoever follows [project] what its settings are now.
  void publishSettings(String? project) => _publish(project, prompts: false);

  /// The same for its skills and agents.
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

  Future<void> _serveWrite(LivePeer peer, SyncProjectWrite write) => _answer(
    peer,
    write.requestId,
    "write to ${write.project}",
    (turns) async {
      if (!await _host.isProject(write.project)) return false;
      await turns.writeProject(write.project, write.settings);
      return true;
    },
  );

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
  /// sends, so the snapshot a write set off reaches a follower first.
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

  /// [project]'s settings, its skills and agents, or both.
  Future<void> _send(
    LivePeer peer,
    String? project, {
    bool settings = true,
    bool prompts = true,
  }) => _inOrder(peer, () async {
    final turns = _host.turns;
    if (turns == null) return;
    if (settings) {
      await peer.send(
        SyncMessage.projectSnapshot(
          project: project,
          settings: turns.projectSettings(project),
          app: turns.appSettings,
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
