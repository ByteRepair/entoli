import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/transcript/reader.dart" show SettingReader;
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../core/l10n/translation.dart";
import "../../providers.dart" show showAdvancedProvider;
import "advanced.dart";
import "scope.dart";

/// A part of Settings: a category, a section of one, or a row. Parts nest,
/// and one is drawn only where every [SettingsFilter] lets it through and,
/// for a part with [parts], where one of them is drawn.
abstract mixin class SettingsPart {
  /// Stable across builds, so a filter can name the part.
  String get id;

  /// The level [values] are read at.
  ScopeAddress get at => const AppAddress();

  /// What the part itself sets; a parent's own are usually none.
  List<AdvancedValue> get values => const [];

  /// The parts inside it, none for a row.
  List<SettingsPart> get parts => const [];

  /// Whether this device can do what the part is for.
  bool supported(SettingReader reader) => true;

  /// How the part stands with Advanced Settings.
  AdvancedSight sight(SettingReader reader) => AdvancedSight.of(
    values,
    scopeAt(reader, at),
    showAll: reader.watch(showAdvancedProvider),
  );

  /// Whether the part is drawn, and what to say where it is not.
  SettingsVerdict verdict(SettingReader reader) {
    for (final filter in reader.watch(settingsFiltersProvider)) {
      final verdict = filter.judge(this, reader);
      if (!verdict.shown) return verdict;
    }
    if (parts.isEmpty || parts.any((p) => p.verdict(reader).shown)) {
      return const SettingsVerdict.shown();
    }
    return const SettingsVerdict.hidden();
  }
}

/// A row of [values] at [at], judged like any other part.
class SettingsRow with SettingsPart {
  const SettingsRow(this.values, {this.at = const AppAddress()});

  @override
  final List<AdvancedValue> values;

  @override
  final ScopeAddress at;

  @override
  String get id =>
      [for (final v in values) ...v.settings.map((s) => s.key)].join(",");
}

/// Whether a part is drawn, and the [notice] that says why not, given the
/// row's title, where a change of the user's own hid it.
class SettingsVerdict {
  const SettingsVerdict.shown() : shown = true, notice = null;

  const SettingsVerdict.hidden([this.notice]) : shown = false;

  final bool shown;
  final Phrase Function(String title)? notice;
}

/// One reason Settings leaves a part out.
abstract class SettingsFilter {
  const SettingsFilter();

  SettingsVerdict judge(SettingsPart part, SettingReader reader);
}

/// Leaves out what this device cannot do, so its page never has to say so.
class SupportedFilter extends SettingsFilter {
  const SupportedFilter();

  @override
  SettingsVerdict judge(SettingsPart part, SettingReader reader) =>
      part.supported(reader)
      ? const SettingsVerdict.shown()
      : const SettingsVerdict.hidden();
}

/// Leaves out the advanced settings at their defaults while Advanced
/// Settings is hidden.
class AdvancedFilter extends SettingsFilter {
  const AdvancedFilter();

  @override
  SettingsVerdict judge(SettingsPart part, SettingReader reader) =>
      part.sight(reader).drawn
      ? const SettingsVerdict.shown()
      : SettingsVerdict.hidden(
          (title) => Phrase(
            (tr) => tr.settings.titleIsAnAdvancedSetting(title: title),
          ),
        );
}

/// The filters every part passes through, in order.
final settingsFiltersProvider = Provider<List<SettingsFilter>>(
  (ref) => const [SupportedFilter(), AdvancedFilter()],
);
