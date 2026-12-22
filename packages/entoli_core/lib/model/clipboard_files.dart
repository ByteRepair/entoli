import "models.dart";

/// What a paste brings that is not text: files copied in a file manager, an
/// image copied on its own.
abstract class ClipboardFiles {
  /// Whether [read] would find any, asked when the field's menu opens without
  /// reading them; false where the platform cannot say.
  Future<bool> hasFiles();

  /// Asked when the user pastes; empty when the clipboard holds text or nothing,
  /// and the field pastes as usual.
  Future<List<Attachment>> read();
}
