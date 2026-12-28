import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/models.dart" show ModelChoice;
import "package:entoli_core/model/settings/setting.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/busy.dart";

import "../../app/settings/advanced.dart";
import "../../app/settings/scope.dart";
import "../../core/l10n/translation.dart";
import "../../app/settings/model_roles.dart" show defaultRole;
import "../../providers.dart"
    show
        appSettingsAtProvider,
        automaticModelProvider,
        deviceModelsAtProvider,
        modelRoles,
        pickedModelProvider;
import "../widgets/enabled_rows.dart";
import "../widgets/environment_section.dart";
import "../widgets/model_picker.dart";
import "../widgets/resettable_field.dart";
import "../widgets/thinking_slider.dart";
import "advanced_row.dart";
import "scope_of.dart";
import "settings_part_page.dart";

export "scope_of.dart";

/// One setting at one level, drawn as the control its value wants. Where unset
/// is offered is the scope's to say (`SettingsScope.offersUnset`), and where a
/// reset would change anything (`SettingsScope.offersReset`).

/// Whether [setting] may be changed at [scope]: a paired device's own value
/// is drawn here, and only that device can change it.
bool changeableAt(SettingsScope scope, Setting setting) =>
    scope.writable(setting);

/// Whose setting a lower level follows.
Owner whoseSetting(SettingsScope level) => switch (level) {
  AppScope() => Owner.app,
  ProjectScope(project: null) => Owner.defaultProject,
  ProjectScope() => Owner.project,
  ChatScope() => Owner.chat,
};

/// The reset a control over one setting carries.
extension ScopedReset on SettingsScope {
  /// The reset of [setting] at this level, null where it would change
  /// nothing. [describe] names a value the way the control shows it.
  Reset? resetOf<T extends Object>(
    Setting<T> setting, {
    required String title,
    required void Function(T? value) write,
    String Function(T value)? describe,
  }) {
    if (!offersReset(setting)) return null;
    final held = own(setting)!;
    final back = inherited(setting);
    final value = back == null ? null : describe?.call(back) ?? "$back";
    return Reset(
      title: title,
      to: switch (above(setting)) {
        final level? => TheLevelAbove(whoseSetting(level), value),
        null => TheDefault(value),
      },
      restore: () => write(null),
      undo: () => write(held),
    );
  }
}

/// [control] as an [AdvancedRow] where [value] is advanced at [scope]'s level;
/// the declaration alone decides where a row hides.
Widget _filtered(
  AdvancedValue value, {
  required SettingsScope scope,
  required ScopeAddress at,
  required String title,
  required Widget control,
}) => value.isAdvancedAt(scope.level)
    ? AdvancedRow(
        title: title,
        values: [value],
        at: at,
        ownReset: true,
        child: control,
      )
    : Filtered(
        part: SettingsRow([value], at: at),
        child: control,
      );

/// [child] greyed where [setting] can only be changed on the device whose
/// settings these are: a paired device's own value is read here, changed
/// there.
Widget _changeable(SettingsScope scope, Setting setting, Widget child) =>
    EnabledRows(enabled: changeableAt(scope, setting), child: child);

/// A switch over [setting] at [at], three-way where the level inherits.
class ScopedSwitch extends ConsumerWidget {
  const ScopedSwitch({
    super.key,
    required this.setting,
    required this.at,
    required this.title,
    this.subtitle,
    this.enabled = true,
    this.write,
  });

  final Setting<bool> setting;
  final ScopeAddress at;
  final String title;
  final String? subtitle;

  /// Whether the switch can be flipped; the reset stays live.
  final bool enabled;

  /// The write where a change sets off more than the key, null clearing it.
  final Future<void> Function(bool? value)? write;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scope = scopeOf(ref, at);
    void set(bool? value) => guarded(
      context,
      () => write?.call(value) ?? scope.write(setting, value),
    );
    return _changeable(
      scope,
      setting,
      _filtered(
        AdvancedSetting(setting),
        scope: scope,
        at: at,
        title: title,
        control: ResettableSwitch(
          title: title,
          subtitle: subtitle,
          value: scope.resolve(setting) ?? false,
          enabled: enabled,
          onChanged: set,
          reset: scope.resetOf(
            setting,
            title: title,
            write: set,
            describe: (on) => on ? context.tr.shell.on : context.tr.shell.off,
          ),
        ),
      ),
    );
  }
}

/// A choice over [setting] at [at]: a dropdown with an inherited entry at a
/// level that inherits, or a segmented button where [segmented].
class ScopedChoice<T extends Object> extends ConsumerWidget {
  const ScopedChoice({
    super.key,
    required this.setting,
    required this.at,
    required this.title,
    required this.options,
    this.unsetMeans,
    this.unsetLabel,
    this.description,
    this.segmented = false,
    this.disabled = const {},
    this.write,
  });

  final Setting<T> setting;
  final ScopeAddress at;
  final String title;

  final Map<T, String> options;

  /// What nothing set stands for where no level above says.
  final T? unsetMeans;

  /// How nothing set reads where no option names it: "Per model".
  final String? unsetLabel;
  final String? description;
  final bool segmented;
  final Set<T> disabled;
  final Future<void> Function(T? value)? write;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scope = scopeOf(ref, at);
    // Read here, above the [EnabledRows] this control adds for its own key.
    final live = EnabledRows.of(context) && changeableAt(scope, setting);
    return _changeable(
      scope,
      setting,
      _filtered(
        AdvancedSetting(setting),
        scope: scope,
        at: at,
        title: title,
        control: _control(context, scope, live),
      ),
    );
  }

  Widget _control(BuildContext context, SettingsScope scope, bool live) {
    void set(T? value) => guarded(
      context,
      () => write?.call(value) ?? scope.write(setting, value),
    );
    final value = scope.shown(setting);
    final inherits = scope.offersUnset(setting);
    final inherited = scope.inherited(setting) ?? unsetMeans;
    // A default no option carries, such as a count between two, is named by
    // its value.
    String describe(T value) => options[value] ?? "$value";
    final reset = scope.resetOf(
      setting,
      title: title,
      write: set,
      describe: describe,
    );
    if (segmented) {
      return LabelledField(
        label: title,
        child: ResettableField(
          reset: reset,
          child: SegmentedButton<T>(
            segments: [
              for (final MapEntry(key: v, value: label) in options.entries)
                ButtonSegment(
                  value: v,
                  label: Text(label),
                  tooltip: v == inherited
                      ? context.tr.common.defaultLabel
                      : null,
                  enabled: !disabled.contains(v),
                ),
            ],
            selected: {?value},
            emptySelectionAllowed: value == null,
            onSelectionChanged: live ? (picked) => set(picked.first) : null,
          ),
        ),
      );
    }
    return ResettableDropdown<T>(
      label: title,
      value: value,
      reset: reset,
      offersUnset: inherits,
      inherited: inherited == null ? unsetLabel : describe(inherited),
      standard: inherited,
      options: options,
      disabled: disabled,
      description: description,
      onChanged: set,
    );
  }
}

/// A choice over [setting] at [at] whose options want explaining: a radio row
/// each.
class ScopedRadios<T extends Object> extends ConsumerWidget {
  const ScopedRadios({
    super.key,
    required this.setting,
    required this.at,
    required this.title,
    required this.options,
  });

  final Setting<T> setting;
  final ScopeAddress at;

  final String title;

  final Map<T, ({String name, String about})> options;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scope = scopeOf(ref, at);
    // Read here, above the [EnabledRows] this control adds for its own key.
    final live = EnabledRows.of(context) && changeableAt(scope, setting);
    void set(T? value) => guarded(context, () => scope.write(setting, value));
    return _changeable(
      scope,
      setting,
      ResettableField(
        reset: scope.resetOf(
          setting,
          title: title,
          write: set,
          describe: (value) => options[value]?.name ?? "$value",
        ),
        child: RadioGroup<T>(
          groupValue: scope.shown(setting),
          onChanged: (value) {
            if (live) set(value);
          },
          child: Column(
            children: [
              for (final MapEntry(key: value, value: (:name, :about))
                  in options.entries)
                RadioListTile<T>(
                  value: value,
                  enabled: live,
                  title: Text(name),
                  subtitle: Text(about),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A choice over ordered [stops] drawn as a slider: the value stands where the
/// level above does until this one picks.
class ScopedLevels<T extends Object> extends ConsumerWidget {
  const ScopedLevels({
    super.key,
    required this.setting,
    required this.at,
    required this.title,
    required this.stops,
    this.help,
  });

  final Setting<T> setting;
  final ScopeAddress at;
  final String title;
  final Map<T, String> stops;
  final String? help;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scope = scopeOf(ref, at);
    final own = scope.shown(setting);
    final inherited = scope.inherited(setting);
    final shown = own ?? inherited ?? stops.keys.first;
    void set(T? value) => guarded(context, () => scope.write(setting, value));
    final slider = ThinkingSlider<T>(
      stops: stops,
      value: shown,
      onChanged: set,
      help: help,
    );
    return _changeable(
      scope,
      setting,
      _filtered(
        AdvancedSetting(setting),
        scope: scope,
        at: at,
        title: title,
        control: LabelledField(
          label: title,
          child: ResettableField(
            reset: scope.resetOf(
              setting,
              title: title,
              write: set,
              describe: (level) => stops[level] ?? "$level",
            ),
            child: slider,
          ),
        ),
      ),
    );
  }
}

class ScopedCount extends ConsumerWidget {
  const ScopedCount({
    super.key,
    required this.setting,
    required this.at,
    required this.title,
    required this.stops,
    this.unsetMeans = 0,
    this.describe,
  });

  final Setting<int> setting;
  final ScopeAddress at;
  final String title;
  final List<int> stops;
  final int unsetMeans;

  /// Names a stop where its number is not what it reads as, such as Off for 0.
  final String Function(int stop)? describe;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scope = scopeOf(ref, at);
    void set(int? value) => guarded(context, () => scope.write(setting, value));
    String stopName(int count) {
      final stop = ResettableSlider.snap(stops, count);
      return describe?.call(stop) ?? "$stop";
    }

    return _changeable(
      scope,
      setting,
      _filtered(
        AdvancedSetting(setting),
        scope: scope,
        at: at,
        title: title,
        control: ResettableSlider(
          label: title,
          value: scope.resolve(setting) ?? unsetMeans,
          stops: stops,
          describe: describe,
          onChanged: set,
          reset: scope.resetOf(
            setting,
            title: title,
            write: set,
            describe: stopName,
          ),
        ),
      ),
    );
  }
}

/// A model over the pair of keys holding its provider and its id, written in
/// one change.
class ScopedModel extends ConsumerWidget {
  const ScopedModel({
    super.key,
    required this.keys,
    required this.at,
    required this.title,
    this.offLabel,
    this.description,
    this.inherited,
    this.write,
  });

  final ({Setting<String> provider, Setting<String> model}) keys;
  final ScopeAddress at;
  final String title;

  /// What turning it off is called, at the app's level.
  final String? offLabel;
  final String? description;

  /// What nothing picked here falls back to, where a level above picks; at
  /// the app's level it is Automatic.
  final ModelChoice? inherited;

  /// The write where a change sets off more than the keys.
  final Future<void> Function(ModelChoice choice)? write;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scope = scopeOf(ref, at);
    final changeable =
        changeableAt(scope, keys.provider) && changeableAt(scope, keys.model);
    return EnabledRows(
      enabled: changeable,
      child: _filtered(
        AdvancedModel(keys),
        scope: scope,
        at: at,
        title: title,
        control: _control(context, ref, scope),
      ),
    );
  }

  /// A chat's own pick, resolved as its turns resolve it.
  ModelChoice _ownPick(WidgetRef ref, SettingsScope scope) {
    final origin = scope.origin;
    final settings = ref.watch(appSettingsAtProvider(origin));
    final provider = scope.own(keys.provider);
    final pick = (
      // A provider a sync replaced shows as the one turns run on.
      providerId: provider == null ? null : settings.providerNow(provider),
      modelId: scope.own(keys.model),
    );
    return ref
        .watch(deviceModelsAtProvider(origin))
        .here(modelRoles.slotOf(defaultRole), pick);
  }

  Widget _control(BuildContext context, WidgetRef ref, SettingsScope scope) {
    // A chat's own pick stands in for the app's.
    final origin = scope.origin;
    final slot = modelRoles.slotOf(inherited == null ? keys : defaultRole);
    final at = (keys: keys, origin: origin);
    return LabelledField(
      label: title,
      child: ModelPicker(
        title: title,
        origin: origin,
        choice: inherited == null
            ? ref.watch(pickedModelProvider(at))
            : _ownPick(ref, scope),
        offLabel: offLabel,
        standsFor: inherited ?? ref.watch(automaticModelProvider(at)),
        slot: slot,
        helperOffText: description,
        onChanged: (choice) => guarded(
          context,
          () =>
              write?.call(choice) ??
              scope.writeAll({
                keys.provider: choice.providerId,
                keys.model: choice.modelId,
              }),
        ),
      ),
    );
  }
}

/// Name and value pairs at [at]: the environment a command runs under.
class ScopedEnvironment extends ConsumerWidget {
  const ScopedEnvironment({super.key, required this.setting, required this.at});

  final Setting<Map<String, String>> setting;
  final ScopeAddress at;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scope = scopeOf(ref, at);
    return _changeable(
      scope,
      setting,
      EnvironmentRows(
        env: scope.own(setting) ?? const {},
        onSaved: (entries) =>
            guarded(context, () => scope.write(setting, entries)),
      ),
    );
  }
}
