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

  /// The parts inside it, none for a row.
  List<SettingsPart> get parts => const [];

  /// Whether this device can do what the part is for. What it depends on is
  /// read through [reader]: a category's answer is kept until that changes.
  bool supported(SettingReader reader) => true;

  /// Whether the part is drawn as Advanced Settings stands. Only rows, and
  /// a part advanced as a whole, are ever not.
  bool advancedDrawn(SettingReader reader) => true;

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

/// A row: [values] at [at], kept while held ([heldRowsProvider]).
mixin SettingsRowPart on SettingsPart {
  List<AdvancedValue> get values;

  ScopeAddress get at => const AppAddress();

  @override
  String get id => values.map((v) => v.id).join(",");

  /// How the row stands with Advanced Settings.
  AdvancedSight sight(SettingReader reader) => AdvancedSight.of(
    values,
    scopeAt(reader, at),
    showAll: reader.watch(showAdvancedProvider),
  );

  @override
  bool advancedDrawn(SettingReader reader) =>
      sight(reader).drawn ||
      reader.watch(heldRowsProvider.select((held) => held.contains(id)));
}

/// A row of [values] at [at], judged like any other part.
class SettingsRow with SettingsPart, SettingsRowPart {
  const SettingsRow(this.values, {this.at = const AppAddress()});

  @override
  final List<AdvancedValue> values;

  @override
  final ScopeAddress at;
}

/// The ids of the rows under a finger. A slider writes as it is dragged, and
/// one passing its default must not take its row, or the row's section, out
/// from under the finger.
final heldRowsProvider = NotifierProvider<HeldRows, Set<String>>(HeldRows.new);

class HeldRows extends Notifier<Set<String>> {
  @override
  Set<String> build() => const {};

  void hold(String id) => state = {...state, id};

  void release(String id) {
    // A row let go as the app's state is torn down.
    if (ref.mounted) state = {...state}..remove(id);
  }
}

/// Whether a part is drawn, and the [notice] that says why not, given the
/// row's title, for a row that goes when a change takes it away.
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
      part.advancedDrawn(reader)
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
