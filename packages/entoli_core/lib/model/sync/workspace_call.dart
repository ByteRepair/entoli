import "package:freezed_annotation/freezed_annotation.dart";

import "../confined_workspace.dart";
import "../settings/keys.dart";
import "../workspace.dart";

part "workspace_call.freezed.dart";
part "workspace_call.g.dart";

/// One call of a [Workspace]'s, made on one device and run [on] the other's.
/// A file's text is not in it, nor in its answer: it crosses beside them.
/// A case added, removed or renamed is a change of the protocol's.
@freezed
sealed class WorkspaceCall with _$WorkspaceCall {
  const WorkspaceCall._();

  const factory WorkspaceCall.list(String dir) = ListCall;
  const factory WorkspaceCall.readHead(String path) = ReadHeadCall;
  const factory WorkspaceCall.read(String path) = ReadCall;

  /// [bytes] is how long the text is.
  const factory WorkspaceCall.write(String path, int bytes) = WriteCall;
  const factory WorkspaceCall.rename(String path, String name) = RenameCall;
  const factory WorkspaceCall.createFolder(String dir, String name) =
      CreateFolderCall;
  const factory WorkspaceCall.createFile(String dir, String name) =
      CreateFileCall;
  const factory WorkspaceCall.delete(List<String> paths) = DeleteCall;

  factory WorkspaceCall.fromJson(Map<String, dynamic> json) =>
      _$WorkspaceCallFromJson(json);

  /// The largest file one reads or writes: what a chat kept offline may
  /// come to.
  static const maxFileBytes = SettingKeys.keepOfflineMaxBytes;

  /// Whether a whole file is in memory while it runs.
  bool get movesFile => this is ReadCall || this is WriteCall;

  /// [text] brings what a write is to save, [bytes] of it. It is asked for
  /// only where the file may be written.
  Future<WorkspaceAnswer> on(
    ConfinedWorkspace workspace, {
    required Future<String> Function(int bytes) text,
  }) async {
    switch (this) {
      case ListCall(:final dir):
        return WorkspaceAnswer(entries: await workspace.list(dir));
      case ReadHeadCall(:final path):
        final head = await workspace.readTextHead(path);
        return WorkspaceAnswer(
          text: head?.text,
          truncated: head?.truncated ?? false,
        );
      case ReadCall(:final path):
        return WorkspaceAnswer(text: await workspace.readText(path));
      case WriteCall(:final path, :final bytes):
        workspace.checkWrite(path, bytes);
        await workspace.writeText(path, await text(bytes));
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

    /// Null where what was read is not text.
    @JsonKey(includeFromJson: false, includeToJson: false) String? text,

    /// Whether [text] stops short of the file's end.
    @Default(false) bool truncated,
    String? path,
  }) = _WorkspaceAnswer;

  factory WorkspaceAnswer.fromJson(Map<String, dynamic> json) =>
      _$WorkspaceAnswerFromJson(json);
}
