import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/llm_provider.dart";
import "package:entoli_core/model/models.dart" show ModelChoice;
import "package:entoli_core/model/settings/setting.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/busy.dart";

import "../../app/settings/advanced.dart";
import "../../app/settings/scope.dart";
import "../../core/l10n/translation.dart";
import "../../providers.dart" show appSettingsProvider;
import "../widgets/enabled_rows.dart";
import "../widgets/environment_section.dart";
import "../widgets/model_picker.dart";
import "../widgets/resettable_field.dart";
import "../widgets/thinking_slider.dart";
import "advanced_row.dart";
import "scope_of.dart";
import "settings_part_page.dart";

export "scope_of.dart";

/// One setting at one level, drawn as the control its value wants: a
/// switch, a choice, a count, a model. Each reads its level through
/// [scopeOf], so what it shows is what that level holds, and writes back
/// through it. Where unset is offered is the scope's to say
/// (`SettingsScope.offersUnset`), and where a reset would change anything
/// (`SettingsScope.offersReset`).

/// Whose setting a lower level follows.
Owner whoseSetting(SettingsScope level) => switch (level) {
  AppScope() => Owner.app,
  ProjectScope(project: null) => Owner.defaultProject,
  ProjectScope() => Owner.project,
  ChatScope() => Owner.chat,
};

/// The reset a control over one setting carries, for every row drawn from
/// a scope, scoped widget or not.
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

/// [control] as an [AdvancedRow] where [value] is advanced at [scope]'s
/// level, so the declaration alone decides where a row hides, and through
/// the filters otherwise. The control carries its own reset.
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
    return _filtered(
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
    );
  }
}

/// A choice over [setting] at [at]: a dropdown, with an inherited entry at
/// a level that inherits, or a segmented button where [segmented].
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

  /// Each value offered, in order, and how it reads.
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
    return _filtered(
      AdvancedSetting(setting),
      scope: scope,
      at: at,
      title: title,
      control: _control(context, scope),
    );
  }

  Widget _control(BuildContext context, SettingsScope scope) {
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
            onSelectionChanged: EnabledRows.of(context)
                ? (picked) => set(picked.first)
                : null,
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

/// A choice over [setting] at [at] whose options want explaining: each a
/// radio row, its name over a line on what it does.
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

  /// What its reset says it puts back.
  final String title;

  /// Each value offered, in order.
  final Map<T, ({String name, String about})> options;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scope = scopeOf(ref, at);
    void set(T? value) => guarded(context, () => scope.write(setting, value));
    return ResettableField(
      reset: scope.resetOf(
        setting,
        title: title,
        write: set,
        describe: (value) => options[value]?.name ?? "$value",
      ),
      child: RadioGroup<T>(
        groupValue: scope.shown(setting),
        onChanged: set,
        child: Column(
          children: [
            for (final MapEntry(key: value, value: (:name, :about))
                in options.entries)
              RadioListTile<T>(
                value: value,
                title: Text(name),
                subtitle: Text(about),
              ),
          ],
        ),
      ),
    );
  }
}

/// A choice over ordered [stops] drawn as a slider, a thinking level the
/// first: the value stands where the level above does until this one
/// picks.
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
    return _filtered(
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
    );
  }
}

/// A count over [setting] at [at], from [stops].
class ScopedCount extends ConsumerWidget {
  const ScopedCount({
    super.key,
    required this.setting,
    required this.at,
    required this.title,
    required this.stops,
    this.unsetMeans = 0,
  });

  final Setting<int> setting;
  final ScopeAddress at;
  final String title;
  final List<int> stops;
  final int unsetMeans;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scope = scopeOf(ref, at);
    void set(int? value) => guarded(context, () => scope.write(setting, value));
    return _filtered(
      AdvancedSetting(setting),
      scope: scope,
      at: at,
      title: title,
      control: ResettableSlider(
        label: title,
        value: scope.resolve(setting) ?? unsetMeans,
        stops: stops,
        onChanged: set,
        reset: scope.resetOf(
          setting,
          title: title,
          write: set,
          describe: (count) => "${ResettableSlider.snap(stops, count)}",
        ),
      ),
    );
  }
}

/// A model over the pair of keys holding its provider and its id, both
/// written in one change.
class ScopedModel extends ConsumerWidget {
  const ScopedModel({
    super.key,
    required this.keys,
    required this.at,
    required this.title,
    required this.nullLabel,
    this.role = ModelRole.agent,
    this.defaultOf = LlmProviderConfig.chatDefaultOf,
    this.description,
    this.inherited,
    this.resetsToRole = false,
    this.write,
  });

  final ({Setting<String> provider, Setting<String> model}) keys;
  final ScopeAddress at;
  final String title;
  final String nullLabel;
  final ModelRole role;
  final String? Function(LlmProviderConfig) defaultOf;
  final String? description;

  /// What nothing picked here falls back to, where a level above picks.
  final ModelChoice? inherited;

  /// Whether reset goes to the role's own default, which may be the device's
  /// model. An advanced one's always does.
  final bool resetsToRole;

  /// The write where a change sets off more than the keys.
  final Future<void> Function(ModelChoice choice)? write;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scope = scopeOf(ref, at);
    final advanced = AdvancedModel(keys);
    return _filtered(
      advanced,
      scope: scope,
      at: at,
      title: title,
      control: _control(
        context,
        ref,
        scope,
        resetsToRole || advanced.isAdvancedAt(scope.level)
            ? () => scope.roleDefault(keys)
            : null,
      ),
    );
  }

  Widget _control(
    BuildContext context,
    WidgetRef ref,
    SettingsScope scope,
    ModelChoice Function()? resetTo,
  ) {
    final provider = scope.own(keys.provider);
    return LabelledField(
      label: title,
      child: ModelPicker(
        title: title,
        choice: (
          // A provider a sync replaced shows as the one turns run on.
          providerId: provider == null
              ? null
              : ref.watch(appSettingsProvider).providerNow(provider),
          modelId: scope.own(keys.model),
        ),
        nullLabel: nullLabel,
        defaultOf: defaultOf,
        inherited: inherited,
        inherits: scope.parent != null,
        role: role,
        helperOffText: description,
        resetTo: resetTo,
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
    return EnvironmentRows(
      env: scope.own(setting) ?? const {},
      onSaved: (entries) => scope.write(setting, entries),
    );
  }
}
