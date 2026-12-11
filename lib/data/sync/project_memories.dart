import "package:entoli_core/agent/memory/store.dart" show Memories, MemoryEntry;
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/project.dart" show ProjectRef;
import "package:entoli_core/model/sync/protocol.dart";

import "peers.dart";
import "sync_feature.dart";
import "sync_host.dart";

/// A paired device's project's memories, both ends: each read or change
/// asked for as a `memoryCall` and answered with what they read after it.
class ProjectMemories implements SyncFeature {
  ProjectMemories(this._host);

  final SyncHost _host;

  /// Asked for on every call and held nowhere: a call throws where the
  /// device is away, so a page keeps what it last drew.
  Memories of(ProjectRef project) => _RemoteMemories(this, project);

  /// [op] on [project]'s memories, and what they read after it — the
  /// search's answer for a search. Throws where the device is away or did
  /// not go through with it.
  Future<List<MemoryEntry>> _call(
    ProjectRef project,
    String op, {
    String? id,
    String? text,
  }) async {
    final reply = await _host.requests.reply(
      _host.peers[project.device!],
      "memory $op in ${project.project}",
      (requestId) => SyncMessage.memoryCall(
        requestId: requestId,
        project: project.project,
        op: op,
        id: id,
        text: text,
      ),
    );
    if (reply == null || !reply.ok) {
      throw StateError("memories of ${project.device}: $op failed");
    }
    return reply.entries.map(MemoryEntry.fromJson).toList();
  }

  @override
  Future<void> handle(LivePeer peer, SyncMessage message) => switch (message) {
    final SyncMemoryCall call => _serve(peer, call),
    _ => throw ArgumentError.value(message, "message", "not a memory call"),
  };

  Future<void> _serve(LivePeer peer, SyncMemoryCall call) async {
    final turns = _host.turns;
    List<MemoryEntry>? read;
    if (turns != null && await _host.isProject(call.project)) {
      final store = turns.memories(call.project);
      try {
        switch ((call.op, call.id, call.text)) {
          case ("add", _, final String text):
            await store.add(text);
          case ("pin", final String id, _):
            await store.pin(id);
          case ("unpin", final String id, _):
            await store.unpin(id);
          case ("delete", final String id, _):
            await store.delete(id);
          case ("list" || "search", _, _):
            break;
          default:
            // An unknown op, or one missing what it needs, must not read as
            // done.
            throw ArgumentError.value(call.op, "op", "not a memory call");
        }
        read = call.op == "search"
            ? await store.search(call.text ?? "")
            : await store.entries();
      } catch (e) {
        logFailure("sync", "memory ${call.op} for ${peer.deviceId}", e);
      }
    }
    await peer.send(
      SyncMessage.reply(
        requestId: call.requestId,
        ok: read != null,
        entries: [for (final e in read ?? const <MemoryEntry>[]) e.toJson()],
      ),
    );
  }
}

class _RemoteMemories implements Memories {
  _RemoteMemories(this._calls, this._project);

  final ProjectMemories _calls;
  final ProjectRef _project;

  @override
  Future<List<MemoryEntry>> entries() => _calls._call(_project, "list");

  @override
  Future<List<MemoryEntry>> search(String query) =>
      _calls._call(_project, "search", text: query);

  @override
  Future<void> add(String text) => _calls._call(_project, "add", text: text);

  @override
  Future<void> pin(String id) => _calls._call(_project, "pin", id: id);

  @override
  Future<void> unpin(String id) => _calls._call(_project, "unpin", id: id);

  @override
  Future<void> delete(String id) => _calls._call(_project, "delete", id: id);
}
