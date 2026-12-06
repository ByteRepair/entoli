import "../../model/settings/setting.dart";

export "../../model/settings/setting.dart"
    show DefaultedSetting, Setting, SettingsDocument;

/// One field of an integration's settings, under the pencil beside its
/// switch in Settings > Integrations: a [Setting] of the settings schema,
/// kept in `integrations.json`, or in the secret store where [secret], and
/// the words the form asks for it with. A [secret] field is a string.
class IntegrationField<T extends Object> {
  const IntegrationField(
    this.setting, {
    required this.label,
    this.hint,
    this.secret = false,
    this.optional = false,
  });

  final Setting<T> setting;
  final String label;

  /// Says what goes in it, under the field.
  final String? hint;
  final bool secret;

  /// Whether the integration works with the field left empty. A field
  /// with a fallback works empty too.
  final bool optional;

  String get key => setting.key;

  /// Whether [values] fills this field, as far as working goes.
  bool filledIn(SettingsDocument values) =>
      optional || setting is DefaultedSetting || values.read(setting) != null;
}

/// A value of a choice field the form shows by name.
abstract interface class FieldChoice {
  String get label;
}

/// A folder the user picked from the system's file picker: the name it is
/// shown and addressed by, and the platform's handle on it (an iOS bookmark,
/// an Android tree URI), which only the platform reads.
class PickedFolder {
  const PickedFolder({required this.name, required this.ref});

  final String name;
  final String ref;

  /// This folder named apart from [others], `Name (2)` where its name is
  /// taken, so a name finds one folder.
  PickedFolder apartFrom(Iterable<PickedFolder> others) {
    final taken = {for (final other in others) other.name};
    var unique = name;
    for (var n = 2; taken.contains(unique); n++) {
      unique = "$name ($n)";
    }
    return PickedFolder(name: unique, ref: ref);
  }

  static PickedFolder? fromJson(Object? json) => switch (json) {
    {"name": final String name, "ref": final String ref} => PickedFolder(
      name: name,
      ref: ref,
    ),
    _ => null,
  };

  Map<String, String> toJson() => {"name": name, "ref": ref};
}

/// An integration whose settings hold folders picked from the system's
/// file picker: it shows the picker, and says whether a folder still opens.
abstract interface class PicksFolders {
  /// The folder the user picked, or null where they cancelled.
  Future<PickedFolder?> pickFolder();

  /// Whether [folder] can still be opened: not moved, deleted, or left
  /// behind by an app that was removed.
  Future<bool> opens(PickedFolder folder);
}

/// A field holding a list of folders, which the form fills from the
/// integration's picker ([PicksFolders]) rather than from typing.
class FolderListField extends IntegrationField<List<PickedFolder>> {
  const FolderListField(super.setting, {required super.label, super.hint});

  /// How such a field's folders are kept.
  static const codec = JsonCodec<List<PickedFolder>>(
    _decode,
    _encode,
    empty: _isEmpty,
  );

  static List<PickedFolder>? _decode(Object? raw) => raw is List
      ? [for (final item in raw) ?PickedFolder.fromJson(item)]
      : null;

  static Object _encode(List<PickedFolder> folders) => [
    for (final folder in folders) folder.toJson(),
  ];

  static bool _isEmpty(List<PickedFolder> folders) => folders.isEmpty;
}
