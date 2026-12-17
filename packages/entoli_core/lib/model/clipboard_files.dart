import "models.dart";

/// What a paste brings that is not text: files copied in a file manager, an
/// image copied on its own. Text on the clipboard is the field's to paste,
/// so where there is any, and no file list, there is nothing here.
abstract class ClipboardFiles {
  /// Whether [read] would find any, asked when the field's menu opens and
  /// without reading them, which the phones tell the user about. False where
  /// the platform cannot say.
  Future<bool> hasFiles();

  /// Asked when the user pastes. Empty when the clipboard holds text or
  /// nothing, and the field pastes as usual.
  Future<List<Attachment>> read();
}
