import "../../model/l10n/translation.dart";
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
  final Phrase label;

  /// Says what goes in it, under the field.
  final Phrase? hint;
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
  Phrase get label;
}
