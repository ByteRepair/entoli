import "dart:typed_data";

/// Which files a chooser offers; each platform filters on the field it knows
/// (extensions on the desktops, MIME types on Android, uniform type identifiers
/// on Apple's), so a filter names whichever apply.
class FileTypes {
  const FileTypes({
    required this.label,
    this.extensions = const [],
    this.mimeTypes = const [],
    this.uniformTypeIdentifiers = const [],
  });

  final String label;
  final List<String> extensions;
  final List<String> mimeTypes;
  final List<String> uniformTypeIdentifiers;

  FileTypes named(String label) => FileTypes(
    label: label,
    extensions: extensions,
    mimeTypes: mimeTypes,
    uniformTypeIdentifiers: uniformTypeIdentifiers,
  );
}

/// A file the user chose; on Android [path] is a copy the chooser made under
/// the cache.
abstract interface class PickedFile {
  String get path;
  String get name;
  String? get mimeType;
  Future<Uint8List> readAsBytes();
}

/// The platform's chooser; an interface so a page that opens one can be driven
/// in a test, where no plugin answers.
abstract interface class FilePicker {
  Future<String?> folder({required String confirmLabel});

  Future<PickedFile?> file({String? confirmLabel, FileTypes? types});

  Future<List<PickedFile>> files({String? confirmLabel, FileTypes? types});

  /// Images: the photo library on a phone, files offered as images elsewhere.
  Future<List<PickedFile>> images();

  bool get canTakePhoto;

  Future<PickedFile?> photo();
}
