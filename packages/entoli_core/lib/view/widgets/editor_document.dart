import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../model/workspace.dart";
import "../../transcript/storage.dart";

/// What a `TextFileView` edits: a file on disk, or text a page holds and is
/// handed back.
sealed class EditorDocument {
  const EditorDocument();

  /// The name highlighting goes by, given the one the bar shows.
  String grammarName(String title);

  /// The text, or null where the bytes are not text.
  Future<WorkspaceText?> read(WidgetRef ref);
}

/// A file, read up to the view's cap and written back in place.
final class FileDocument extends EditorDocument {
  const FileDocument(this.path);

  final String path;

  @override
  String grammarName(String title) => title;

  @override
  Future<WorkspaceText?> read(WidgetRef ref) =>
      ref.read(workspaceProvider).readTextHead(path);

  /// A plain write rather than through a rename: a rename makes a new file,
  /// which drops the mode an agent's script was given.
  Future<void> write(WidgetRef ref, String text) =>
      ref.read(fileSystemProvider).file(path).writeAsString(text);

  /// The whole file, for when only its head was read.
  Future<String> readWhole(WidgetRef ref) =>
      ref.read(fileSystemProvider).file(path).readAsString();
}

/// Markdown a page is editing, such as a prompt: opened for editing, and on
/// [saveLabel] popped back to whoever opened it rather than written.
final class DraftDocument extends EditorDocument {
  const DraftDocument({required this.text, this.hint, this.saveLabel = "Save"});

  final String text;

  /// What the editor shows while it is empty.
  final String? hint;

  /// Save where the text is kept, Send where it goes on to the model.
  final String saveLabel;

  @override
  String grammarName(String title) => "draft.md";

  @override
  Future<WorkspaceText?> read(WidgetRef ref) async =>
      WorkspaceText(text, truncated: false);
}
