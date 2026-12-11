import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../model/workspace.dart";
import "../../transcript/storage.dart";

/// What a `TextFileView` edits: a file on disk, or text a page holds and is
/// handed back. The view asks the document rather than which kind it is.
sealed class EditorDocument {
  const EditorDocument();

  /// The name highlighting goes by, given the one the bar shows.
  String grammarName(String title);

  /// The text, or null where the bytes are not text.
  Future<WorkspaceText?> read(WidgetRef ref);

  /// Opened for writing rather than to be read first.
  bool get opensEditing;

  /// Whether save is offered with nothing changed.
  bool get savableUnchanged;

  /// Whether another app can be handed it.
  bool get opensElsewhere;

  /// What the editor shows while the text is empty.
  String? get hint;
}

/// A file, read up to the view's cap and written back in place.
final class FileDocument extends EditorDocument {
  const FileDocument(this.path, {this.workspace});

  final String path;

  /// What [path] is in. Null is this device's disk.
  final Workspace? workspace;

  Workspace _in(WidgetRef ref) => workspace ?? ref.read(workspaceProvider);

  @override
  String grammarName(String title) => title;

  @override
  Future<WorkspaceText?> read(WidgetRef ref) => _in(ref).readTextHead(path);

  @override
  bool get opensEditing => false;

  @override
  bool get savableUnchanged => false;

  @override
  bool get opensElsewhere => workspace?.isOnDevice ?? true;

  @override
  String? get hint => null;

  Future<void> write(WidgetRef ref, String text) =>
      _in(ref).writeText(path, text);

  /// The whole file, for when only its head was read.
  Future<String> readWhole(WidgetRef ref) => _in(ref).readText(path);
}

/// Markdown a page is editing, such as a prompt: opened for editing, and on
/// save popped back to whoever opened it rather than written.
final class DraftDocument extends EditorDocument {
  const DraftDocument({required this.text, this.hint});

  final String text;

  @override
  final String? hint;

  @override
  String grammarName(String title) => "draft.md";

  @override
  Future<WorkspaceText?> read(WidgetRef ref) async =>
      WorkspaceText(text, truncated: false);

  @override
  bool get opensElsewhere => false;

  @override
  bool get opensEditing => true;

  /// Handed back even unchanged: Send sends it.
  @override
  bool get savableUnchanged => true;
}
