import "dart:convert";
import "dart:typed_data";

import "package:entoli_core/model/sync/workspace_call.dart";
import "package:entoli_core/model/workspace.dart";
import "package:path/path.dart" as p;

/// What a [RemoteWorkspace] throws where its device refused, or is away.
class RemoteWorkspaceFailure implements Exception {
  const RemoteWorkspaceFailure(this.message);

  static const outOfReach = RemoteWorkspaceFailure(
    "The device is out of reach.",
  );

  final String message;

  /// This failure as [device]'s.
  RemoteWorkspaceFailure on(String device) =>
      RemoteWorkspaceFailure("$device: $message");

  @override
  String toString() => message;
}

/// Makes a call on the home device, [file] being what it writes there, and
/// throws a [RemoteWorkspaceFailure] where it did not go through.
typedef MakeCall =
    Future<WorkspaceAnswer> Function(WorkspaceCall call, {Uint8List? file});

/// A chat's files on its home device: each call is made there, and what it
/// read is held here in memory alone. One that fails throws, so an editor
/// keeps what was typed.
class RemoteWorkspace implements Workspace {
  const RemoteWorkspace(this._call);

  static const root = "/";

  final MakeCall _call;

  @override
  bool get isOnDevice => false;

  @override
  Future<List<WorkspaceEntry>> list(String dir) async =>
      (await _call(WorkspaceCall.list(_wire(dir)))).entries;

  @override
  Future<WorkspaceText?> readTextHead(String path) async {
    final answer = await _call(WorkspaceCall.readHead(_wire(path)));
    return switch (answer.text) {
      final text? => WorkspaceText(text, truncated: answer.truncated),
      null => null,
    };
  }

  @override
  Future<String> readText(String path) async =>
      (await _call(WorkspaceCall.read(_wire(path)))).text!;

  @override
  Future<void> writeText(String path, String text) async {
    final file = utf8.encode(text);
    await _call(WorkspaceCall.write(_wire(path), file.length), file: file);
  }

  @override
  Future<String> rename(String path, String name) async =>
      (await _call(WorkspaceCall.rename(_wire(path), name))).path!;

  @override
  Future<void> createFolder(String dir, String name) =>
      _call(WorkspaceCall.createFolder(_wire(dir), name));

  @override
  Future<String> createFile(String dir, String name) async =>
      (await _call(WorkspaceCall.createFile(_wire(dir), name))).path!;

  @override
  Future<void> deleteEntries(List<String> paths) =>
      _call(WorkspaceCall.delete(paths.map(_wire).toList()));

  /// The explorer joins paths in this device's style.
  static String _wire(String path) => p.url.joinAll(p.split(path));
}
