import "../../model/workspace.dart";

/// What a document's save reports back to the editor it is open in.
abstract interface class DocumentHost {
  /// [write] runs with the editor showing it is busy.
  Future<void> whileWriting(Future<void> Function() write);

  /// [text] is saved where it came from and the editor stays open on it.
  void savedInPlace(String text);

  /// [text] goes back to whoever opened the editor, which closes.
  void handBack(String text);
}

/// What a `TextFileView` edits: a file on disk, or text a page holds and is
/// handed back. The view asks the document rather than which kind it is.
sealed class EditorDocument {
  const EditorDocument();

  /// The name highlighting goes by, given the one the bar shows.
  String grammarName(String title);

  /// The text, or null where the bytes are not text.
  Future<WorkspaceText?> read();

  /// Opened for writing rather than to be read first.
  bool get opensEditing;

  /// Whether save is offered with nothing changed.
  bool get savableUnchanged;

  /// What the editor shows while the text is empty.
  String? get hint;

  /// Where on this device another app can open it, or null where none can.
  String? get pathOnDevice;

  bool get opensElsewhere => pathOnDevice != null;

  Future<void> save(String text, DocumentHost host);

  /// What Copy puts on the clipboard: [shown], or the whole where it was too
  /// large to be shown and [shown] is null.
  Future<String> copyText(String? shown);
}

/// A file, read up to the view's cap and written back in place.
final class FileDocument extends EditorDocument {
  const FileDocument(this.path, {required this.workspace});

  final String path;

  /// What [path] is in.
  final Workspace workspace;

  @override
  String grammarName(String title) => title;

  @override
  Future<WorkspaceText?> read() => workspace.readTextHead(path);

  @override
  bool get opensEditing => false;

  @override
  bool get savableUnchanged => false;

  @override
  String? get hint => null;

  @override
  String? get pathOnDevice => workspace.isOnDevice ? path : null;

  @override
  Future<void> save(String text, DocumentHost host) =>
      host.whileWriting(() async {
        await workspace.writeText(path, text);
        host.savedInPlace(text);
      });

  @override
  Future<String> copyText(String? shown) async =>
      shown ?? await workspace.readText(path);
}

/// Markdown a page is editing, such as a prompt: opened for editing, and on
/// save handed back to whoever opened it rather than written.
final class DraftDocument extends EditorDocument {
  const DraftDocument({required this.text, this.hint});

  final String text;

  @override
  final String? hint;

  @override
  String grammarName(String title) => "draft.md";

  @override
  Future<WorkspaceText?> read() async => WorkspaceText(text, truncated: false);

  @override
  bool get opensEditing => true;

  /// Handed back even unchanged: Send sends it.
  @override
  bool get savableUnchanged => true;

  @override
  String? get pathOnDevice => null;

  @override
  Future<void> save(String text, DocumentHost host) async =>
      host.handBack(text);

  @override
  Future<String> copyText(String? shown) async => shown ?? text;
}
