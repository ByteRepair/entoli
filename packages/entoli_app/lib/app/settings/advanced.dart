import "package:entoli_core/model/models.dart" show ModelChoice;
import "package:entoli_core/model/settings/setting.dart";

import "model_roles.dart" show ModelRoleKeys;
import "scope.dart";

/// What an advanced row sets, judged at one level: whether it is advanced
/// there, whether the level holds its default, and the write that puts the
/// default back.
sealed class AdvancedValue {
  const AdvancedValue();

  /// The settings it writes.
  Iterable<Setting> get settings;

  bool isAdvancedAt(SettingScope level);

  bool isDefaultAt(SettingsScope scope);

  Map<Setting, Object?> defaultAt(SettingsScope scope);
}

/// One setting. It is at its default where a reset would change nothing:
/// nothing held, or at the top level a value equal to the default.
final class AdvancedSetting extends AdvancedValue {
  const AdvancedSetting(this.setting);

  final Setting setting;

  @override
  Iterable<Setting> get settings => [setting];

  @override
  bool isAdvancedAt(SettingScope level) => setting.advancedAt.contains(level);

  @override
  bool isDefaultAt(SettingsScope scope) => !scope.offersReset(setting);

  @override
  Map<Setting, Object?> defaultAt(SettingsScope scope) => {setting: null};
}

/// A model role, whose two keys are written together and whose model key
/// carries the flag. Its default is what the app picks itself, which a new
/// provider fills in: so a role is changed where the user picked a model, or
/// picked Off while a provider suggests one.
final class AdvancedModel extends AdvancedValue {
  const AdvancedModel(this.keys, this._suggested);

  final ModelRoleKeys keys;

  /// What the app would pick now, asked only where the row is advanced.
  final ModelChoice Function() _suggested;

  ModelChoice get suggested => _suggested();

  @override
  Iterable<Setting> get settings => [keys.provider, keys.model];

  @override
  bool isAdvancedAt(SettingScope level) =>
      keys.model.advancedAt.contains(level);

  @override
  bool isDefaultAt(SettingsScope scope) =>
      (providerId: scope.own(keys.provider), modelId: scope.own(keys.model)) ==
      _suggested();

  @override
  Map<Setting, Object?> defaultAt(SettingsScope scope) {
    final suggested = _suggested();
    return {keys.provider: suggested.providerId, keys.model: suggested.modelId};
  }
}

/// A control that opens something rather than holding a value, such as a
/// page to add a model: advanced at the app's level, and never changed.
final class AdvancedAction extends AdvancedValue {
  const AdvancedAction();

  @override
  Iterable<Setting> get settings => const [];

  @override
  bool isAdvancedAt(SettingScope level) => level == SettingScope.app;

  @override
  bool isDefaultAt(SettingsScope scope) => true;

  @override
  Map<Setting, Object?> defaultAt(SettingsScope scope) => const {};
}

/// Whether a row of advanced values is drawn at one level, and with what.
final class AdvancedSight {
  /// [values] at [scope], with Advanced Settings shown where [showAll].
  factory AdvancedSight.of(
    List<AdvancedValue> values,
    SettingsScope scope, {
    required bool showAll,
  }) {
    final advanced = [
      for (final v in values)
        if (v.isAdvancedAt(scope.level)) v,
    ];
    return AdvancedSight._(
      values,
      scope,
      advanced: advanced.isNotEmpty,
      changed: advanced.any((v) => !v.isDefaultAt(scope)),
      showAll: showAll,
    );
  }

  /// A whole part that is advanced, drawn while shown or [changed].
  const AdvancedSight.whole({required this.changed, required this.showAll})
    : _values = const [],
      _scope = null,
      advanced = true;

  const AdvancedSight._(
    this._values,
    this._scope, {
    required this.advanced,
    required this.changed,
    required this.showAll,
  });

  final List<AdvancedValue> _values;
  final SettingsScope? _scope;

  /// Whether any value is advanced at this level.
  final bool advanced;

  /// Whether the level holds something other than an advanced default.
  final bool changed;

  /// Whether the reset is live: the level holds something of the row's,
  /// advanced here or not. Asked only of a row that draws one, since a
  /// value's default can be costly or undefined at a level it is not
  /// advanced at.
  bool get offersReset => switch (_scope) {
    final scope? => _values.any((v) => !v.isDefaultAt(scope)),
    null => changed,
  };

  /// Whether the row has a reset's place: it stands for something a level
  /// can hold, not only actions.
  bool get hasReset => _values.any((v) => v is! AdvancedAction);

  /// Whether Advanced Settings is shown.
  final bool showAll;

  /// A row that is not advanced, or is while it is shown or changed.
  bool get drawn => !advanced || showAll || changed;

  /// Drawn only because it is changed: back at its default, it goes.
  bool get drawnOnlyForChange => advanced && !showAll && changed;
}
