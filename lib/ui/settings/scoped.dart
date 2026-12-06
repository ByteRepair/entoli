import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/llm_provider.dart";
import "package:entoli_core/model/models.dart" show ModelChoice;
import "package:entoli_core/model/settings/setting.dart";
import "package:entoli_core/view/widgets/busy.dart";

import "../../app/settings/advanced.dart";
import "../../app/settings/scope.dart";
import "../../providers.dart" show appSettingsProvider;
import "../widgets/enabled_rows.dart";
import "../widgets/environment_section.dart";
import "../widgets/model_picker.dart";
import "../widgets/resettable_field.dart";
import "../widgets/thinking_slider.dart";
import "advanced_row.dart";
import "scope_of.dart";

export "scope_of.dart";

/// One setting at one level, drawn as the control its value wants: a
/// switch, a choice, a count, a model. Each reads its level through
/// [scopeOf], so what it shows is what that level holds, and writes back
/// through it. Where unset is offered is the scope's to say
/// (`SettingsScope.offersUnset`).

/// [control] as an [AdvancedRow] where [value] is advanced at [scope]'s
/// level, so the declaration alone decides where a row hides.
Widget _hiddenIfAdvanced(
  AdvancedValue value, {
  required SettingsScope scope,
  required ScopeAddress at,
  required String title,
  required bool ownReset,
  required Widget control,
}) => value.isAdvancedAt(scope.level)
    ? AdvancedRow(
        title: title,
        values: [value],
        at: at,
        ownReset: ownReset,
        child: control,
      )
    : control;

/// A switch over [setting] at [at], three-way where the level inherits.
class ScopedSwitch extends ConsumerWidget {
  const ScopedSwitch({
    super.key,
    required this.setting,
    required this.at,
    required this.title,
    this.subtitle,
  });

  final Setting<bool> setting;
  final ScopeAddress at;
  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scope = scopeOf(ref, at);
    void set(bool? value) =>
        guarded(context, () => scope.write(setting, value));
    final effective = scope.resolve(setting) ?? false;
    final subtitle = this.subtitle;
    final inherits = scope.offersUnset(setting);
    return _hiddenIfAdvanced(
      AdvancedSetting(setting),
      scope: scope,
      at: at,
      title: title,
      ownReset: inherits,
      control: inherits
          ? InheritableSwitch(
              title: title,
              subtitle: subtitle,
              value: scope.own(setting),
              inherited: effective,
              onChanged: set,
            )
          : SwitchListTile(
              title: Text(title),
              subtitle: subtitle == null ? null : Text(subtitle),
              // Off while disabled, as what it turns on is; the setting
              // is kept for when it is live again.
              value: effective && EnabledRows.of(context),
              onChanged: EnabledRows.of(context) ? set : null,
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
  final String? description;
  final bool segmented;
  final Set<T> disabled;
  final Future<void> Function(T? value)? write;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scope = scopeOf(ref, at);
    return _hiddenIfAdvanced(
      AdvancedSetting(setting),
      scope: scope,
      at: at,
      title: title,
      ownReset: !segmented && scope.offersUnset(setting),
      control: _control(context, scope),
    );
  }

  Widget _control(BuildContext context, SettingsScope scope) {
    void set(T? value) => guarded(
      context,
      () => write?.call(value) ?? scope.write(setting, value),
    );
    final value = scope.shown(setting);
    if (segmented) {
      return LabelledField(
        label: title,
        child: SegmentedButton<T>(
          segments: [
            for (final MapEntry(key: v, value: label) in options.entries)
              ButtonSegment(
                value: v,
                label: Text(label),
                enabled: !disabled.contains(v),
              ),
          ],
          selected: {?value},
          emptySelectionAllowed: value == null,
          onSelectionChanged: EnabledRows.of(context)
              ? (picked) => set(picked.first)
              : null,
        ),
      );
    }
    if (scope.offersUnset(setting)) {
      final inherited = scope.inherited(setting) ?? unsetMeans;
      final dropdown = InheritableDropdown<T>(
        label: title,
        value: value,
        inherited: inherited == null ? null : options[inherited],
        options: options,
        disabled: disabled,
        onChanged: set,
      );
      final description = this.description;
      if (description == null) return dropdown;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          dropdown,
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(
              description,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ],
      );
    }
    return LabelledField(
      label: title,
      child: DropdownButtonFormField<T>(
        key: ValueKey(value),
        initialValue: value,
        isExpanded: true,
        decoration: InputDecoration(helperText: description, helperMaxLines: 3),
        items: [
          for (final MapEntry(key: v, value: label) in options.entries)
            DropdownMenuItem(
              value: v,
              enabled: !disabled.contains(v),
              child: Text(label),
            ),
        ],
        onChanged: !EnabledRows.of(context)
            ? null
            : (picked) {
                if (picked != null) set(picked);
              },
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
    final inherits = scope.offersUnset(setting);
    return _hiddenIfAdvanced(
      AdvancedSetting(setting),
      scope: scope,
      at: at,
      title: title,
      ownReset: inherits,
      control: LabelledField(
        label: title,
        child: inherits && own != null
            ? ResettableField(
                onReset: () => set(null),
                resetLabel: inherited == null
                    ? defaultOptionLabel
                    : "$defaultOptionLabel (${stops[inherited]})",
                child: slider,
              )
            : slider,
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
    return _hiddenIfAdvanced(
      AdvancedSetting(setting),
      scope: scope,
      at: at,
      title: title,
      ownReset: true,
      control: InheritableSlider(
        label: title,
        value: scope.shown(setting),
        stops: stops,
        inherited: scope.inherited(setting) ?? unsetMeans,
        onChanged: (value) =>
            guarded(context, () => scope.write(setting, value)),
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

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scope = scopeOf(ref, at);
    final advanced = advancedModelOf(ref, keys);
    return _hiddenIfAdvanced(
      advanced,
      scope: scope,
      at: at,
      title: title,
      ownReset: true,
      control: _control(
        context,
        ref,
        scope,
        advanced.isAdvancedAt(scope.level) ? () => advanced.suggested : null,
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
          () => scope.writeAll({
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
