import "dart:async";
import "dart:convert";
import "dart:typed_data";

import "package:entoli_core/model/chat_repository.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/sync/protocol.dart";
import "package:entoli_core/model/sync/workspace_call.dart";
import "package:entoli_core/model/workspace.dart" show Workspace;

import "keyed_queue.dart";
import "peers.dart";
import "remote_workspace.dart";
import "resource_transfers.dart";

/// Chats' files worked on from another device, both ends of it: the calls
/// this device makes, and the ones it serves. A file's text crosses apart
/// from its call, in chunks.
class SharedWorkspaces {
  SharedWorkspaces(this._transfers, {required this._hostOf});

  /// The resource a home device asks for a save's text as, by the call's id.
  static const resourcePrefix = ".workspace/";

  final ResourceTransfers _transfers;
  final LivePeer? Function(String chatId) _hostOf;

  final _made = <String, _MadeCall>{};
  int _ids = 0;

  /// Keeps each peer to one file in this device's memory.
  final _files = KeyedQueue();

  Workspace of(String chatId) =>
      RemoteWorkspace((call, {file}) => _make(chatId, call, file));

  Future<WorkspaceAnswer> _make(
    String chatId,
    WorkspaceCall call,
    Uint8List? file,
  ) async {
    final peer = _hostOf(chatId);
    if (peer == null) throw RemoteWorkspaceFailure.outOfReach;
    final id = "w${_ids++}";
    final made = _made[id] = _MadeCall(peer.deviceId, file);
    // Before the call goes: the text is right behind its answer.
    final text = _transfers.expect(
      peer,
      id,
      maxBytes: WorkspaceCall.maxFileBytes,
    );
    try {
      await peer.send(
        SyncMessage.workspaceCall(requestId: id, chatId: chatId, request: call),
      );
      // No timeout: a save nobody heard the end of may still have landed.
      final reply = await peer.wait(made.reply);
      if (reply == null) throw RemoteWorkspaceFailure.outOfReach;
      final SyncWorkspaceAnswer(:answer, :textBytes, :error) = reply;
      if (answer == null) {
        throw RemoteWorkspaceFailure(error ?? "The device did not say why.");
      }
      if (textBytes == null) return answer;
      return answer.copyWith(
        text: await _whole(textBytes, () => peer.wait(text.whole)),
      );
    } finally {
      _made.remove(id);
      _transfers.forget(id);
    }
  }

  void answered(LivePeer peer, SyncWorkspaceAnswer answer) {
    final made = _made[answer.requestId];
    if (made == null || made.deviceId != peer.deviceId) return;
    if (!made.reply.isCompleted) made.reply.complete(answer);
  }

  /// The text of the save [peer] was asked for, which it names by
  /// [resource].
  Uint8List? textFor(LivePeer peer, String resource) {
    final made = _made[resource.substring(resourcePrefix.length)];
    return made?.deviceId == peer.deviceId ? made!.file : null;
  }

  /// Runs [call] on [repo]'s files and tells [peer] what came of it.
  Future<void> serve(
    LivePeer peer,
    SyncWorkspaceCall call,
    ChatRepository? repo,
  ) => call.request.movesFile
      ? _files.run(peer.deviceId, () => _serve(peer, call, repo))
      : _serve(peer, call, repo);

  Future<void> _serve(
    LivePeer peer,
    SyncWorkspaceCall call,
    ChatRepository? repo,
  ) async {
    if (peer.isClosed) return;
    WorkspaceAnswer? answer;
    String? error;
    try {
      answer = await _run(peer, call, repo);
    } catch (e) {
      // Said on the device that asked, where it is still there to hear.
      if (peer.isClosed) {
        logFailure("sync", "a file of ${call.chatId} for ${peer.deviceId}", e);
      }
      error = "$e";
    }
    final read = answer?.text;
    final text = read == null ? null : utf8.encode(read);
    await peer.send(
      SyncMessage.workspaceAnswer(
        requestId: call.requestId,
        answer: answer,
        textBytes: text?.length,
        error: error,
      ),
    );
    if (text != null && text.isNotEmpty) {
      await _transfers.send(peer, call.requestId, text);
    }
  }

  Future<WorkspaceAnswer> _run(
    LivePeer peer,
    SyncWorkspaceCall call,
    ChatRepository? repo,
  ) async {
    if (repo == null || !await repo.isOwn(call.chatId)) {
      throw const RemoteWorkspaceFailure("The chat is not on that device.");
    }
    return call.request.on(
      await repo.sharedWorkspace(call.chatId),
      text: (bytes) => _whole(
        bytes,
        () => _transfers.fetch(
          peer,
          call.chatId,
          "$resourcePrefix${call.requestId}",
          maxBytes: bytes,
        ),
      ),
    );
  }

  /// The text of [size] bytes that [arriving] brings, or a failure where
  /// anything else came.
  static Future<String> _whole(
    int size,
    Future<Uint8List?> Function() arriving,
  ) async {
    if (size == 0) return "";
    final bytes = await arriving();
    if (bytes?.length != size) {
      throw const RemoteWorkspaceFailure("The file did not arrive whole.");
    }
    return utf8.decode(bytes!);
  }
}

/// A call made of a chat's home device and not yet answered.
class _MadeCall {
  _MadeCall(this.deviceId, this.file);

  /// The peer asked: ids are a counter, so any other peer could name one.
  final String deviceId;

  /// What it saves, where it does.
  final Uint8List? file;

  final reply = Completer<SyncWorkspaceAnswer?>();
}
