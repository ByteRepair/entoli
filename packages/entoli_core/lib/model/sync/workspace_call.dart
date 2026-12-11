import "package:freezed_annotation/freezed_annotation.dart";

import "../workspace.dart";

part "workspace_call.freezed.dart";
part "workspace_call.g.dart";

/// One call of a [Workspace]'s, made on one device and run [on] the other's.
/// A case added, removed or renamed is a change of the protocol's.
@freezed
sealed class WorkspaceCall with _$WorkspaceCall {
  const WorkspaceCall._();

  const factory WorkspaceCall.list(String dir) = ListCall;
  const factory WorkspaceCall.readHead(String path) = ReadHeadCall;
  const factory WorkspaceCall.read(String path) = ReadCall;
  const factory WorkspaceCall.write(String path, String text) = WriteCall;
  const factory WorkspaceCall.rename(String path, String name) = RenameCall;
  const factory WorkspaceCall.createFolder(String dir, String name) =
      CreateFolderCall;
  const factory WorkspaceCall.createFile(String dir, String name) =
      CreateFileCall;
  const factory WorkspaceCall.delete(List<String> paths) = DeleteCall;

  factory WorkspaceCall.fromJson(Map<String, dynamic> json) =>
      _$WorkspaceCallFromJson(json);

  Future<WorkspaceAnswer> on(Workspace workspace) async {
    switch (this) {
      case ListCall(:final dir):
        return WorkspaceAnswer(entries: await workspace.list(dir));
      case ReadHeadCall(:final path):
        return WorkspaceAnswer(head: await workspace.readTextHead(path));
      case ReadCall(:final path):
        return WorkspaceAnswer(text: await workspace.readText(path));
      case WriteCall(:final path, :final text):
        await workspace.writeText(path, text);
      case RenameCall(:final path, :final name):
        return WorkspaceAnswer(path: await workspace.rename(path, name));
      case CreateFolderCall(:final dir, :final name):
        await workspace.createFolder(dir, name);
      case CreateFileCall(:final dir, :final name):
        return WorkspaceAnswer(path: await workspace.createFile(dir, name));
      case DeleteCall(:final paths):
        await workspace.deleteEntries(paths);
    }
    return const WorkspaceAnswer();
  }
}

/// What a [WorkspaceCall] returned, under what it is.
@freezed
abstract class WorkspaceAnswer with _$WorkspaceAnswer {
  const factory WorkspaceAnswer({
    @Default(<WorkspaceEntry>[]) List<WorkspaceEntry> entries,
    WorkspaceText? head,
    String? text,
    String? path,
  }) = _WorkspaceAnswer;

  factory WorkspaceAnswer.fromJson(Map<String, dynamic> json) =>
      _$WorkspaceAnswerFromJson(json);
}
