import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../model/l10n/translation.dart";
import "../../model/workspace.dart";
import "../../transcript/storage.dart";

/// Runs one write to a folder the app keeps read-only, unlocked for it
/// alone: a skill's folder, open in the explorer.
typedef WriteGuard = Future<void> Function(Future<void> Function() write);

Future<void> _unguarded(Future<void> Function() write) => write();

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

  /// What the bar's save is called.
  Phrase get saveLabel;

  /// Whether save is offered with nothing changed.
  bool get savableUnchanged;

  /// What the editor shows while the text is empty.
  String? get hint;
}

/// A file, read up to the view's cap and written back in place.
final class FileDocument extends EditorDocument {
  const FileDocument(this.path, {this.guard = _unguarded});

  final String path;

  /// What every write to it runs under.
  final WriteGuard guard;

  @override
  String grammarName(String title) => title;

  @override
  Future<WorkspaceText?> read(WidgetRef ref) =>
      ref.read(workspaceProvider).readTextHead(path);

  @override
  bool get opensEditing => false;

  @override
  Phrase get saveLabel => Phrase((tr) => tr.common.save);

  @override
  bool get savableUnchanged => false;

  @override
  String? get hint => null;

  /// A plain write rather than through a rename: a rename makes a new file,
  /// which drops the mode an agent's script was given.
  Future<void> write(WidgetRef ref, String text) =>
      guard(() => ref.read(fileSystemProvider).file(path).writeAsString(text));

  /// The whole file, for when only its head was read.
  Future<String> readWhole(WidgetRef ref) =>
      ref.read(fileSystemProvider).file(path).readAsString();
}

/// Markdown a page is editing, such as a prompt: opened for editing, and on
/// [saveLabel] popped back to whoever opened it rather than written.
final class DraftDocument extends EditorDocument {
  DraftDocument({required this.text, this.hint, Phrase? saveLabel})
    : saveLabel = saveLabel ?? Phrase((tr) => tr.common.save);

  final String text;

  @override
  final String? hint;

  /// Save where the text is kept, Send where it goes on to the model.
  @override
  final Phrase saveLabel;

  @override
  String grammarName(String title) => "draft.md";

  @override
  Future<WorkspaceText?> read(WidgetRef ref) async =>
      WorkspaceText(text, truncated: false);

  @override
  bool get opensEditing => true;

  /// Handed back even unchanged: Send sends it.
  @override
  bool get savableUnchanged => true;
}
