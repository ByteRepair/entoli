import "package:entoli_core/model/l10n/translation.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/formatting.dart" show inK;
import "package:entoli_core/model/model_options.dart";
import "package:entoli_core/model/permission.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/settings/setting.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/busy.dart";
import "package:entoli_core/view/widgets/dialogs.dart";

import "../../app/settings/advanced.dart";
import "../../app/settings/model_roles.dart"
    show classifierRole, defaultRole, imageRole, suggestRole, titleRole;
import "../../app/settings/scope.dart";
import "../../core/l10n/translation.dart";
import "../../providers.dart" show resolvedSettingsAtProvider;
import "../widgets/enabled_rows.dart";
import "../widgets/prompted_row.dart";
import "../widgets/resettable_field.dart";
import "../widgets/section_header.dart";
import "advanced_row.dart";
import "scoped.dart";
import "settings_category.dart";
import "settings_part_page.dart";

const _app = AppAddress();

/// A live reference, not a snapshot: retargeting it retargets every chat
/// that pinned nothing.
ScopedModel newChatModelField(Translations tr) => ScopedModel(
  keys: defaultRole,
  at: _app,
  title: tr.chat.llm,
  offLabel: noneOptionLabel.said(tr),
);

ScopedModel titleModelField(Translations tr) => ScopedModel(
  keys: titleRole,
  at: _app,
  title: tr.settings.titleLlm,
  offLabel: tr.common.off,
  description: tr.settings.namesAChatFromIts,
);

class LlmSettings extends SettingsCategoryPage {
  const LlmSettings({super.key});

  @override
  SettingsCategory get category => SettingsCategory.llms;

  @override
  List<SettingsSection> get sections => const [
    SettingsSection("llms.newChats", _NewChatsSection()),
    SettingsSection.ofRows(
      "llms.agent",
      header: _agentHeader,
      rows: [
        ApproveModeChoice(at: _app),
        _ClassifierRow(),
        _SubAgentDepthRow(),
      ],
    ),
    SettingsSection.ofRows(
      "llms.turns",
      header: _turnsHeader,
      rows: [_RetriesRow(), MaxStepsRow(), _ResponseLengthRow()],
    ),
    SettingsSection.ofRows(
      "llms.compaction",
      header: _compactionHeader,
      rows: [
        _TotalContextRow(),
        _AutoCompactRow(),
        _RecentUserTurnsRow(),
        _ElideToolResultsRow(),
      ],
    ),
  ];
}

class _NewChatsSection extends StatelessWidget {
  const _NewChatsSection();

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SectionHeader(context.tr.settings.newChats),
      newChatModelField(context.tr),
      titleModelField(context.tr),
      const _SuggestRows(),
      ScopedLevels(
        setting: SettingKeys.reasoningEffort,
        at: _app,
        title: context.tr.transcript.thinking,
        stops: reasoningEffortLabels.said(context.tr),
        help: context.tr.settings.howLongAModelThat,
      ),
    ],
  );
}

class _SuggestRows extends ConsumerWidget {
  const _SuggestRows();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tr = context.tr;
    final on =
        ref
            .watch(resolvedSettingsAtProvider(scopeOf(ref, _app).origin))
            .suggestProviderId !=
        null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ScopedModel(
          keys: suggestRole,
          at: _app,
          title: tr.settings.suggestReplies,
          offLabel: tr.common.off,
          description: tr.settings.suggestsRepliesYouMightSend,
        ),
        EnabledRows(
          enabled: on,
          child: ScopedCount(
            setting: SettingKeys.suggestCount,
            at: _app,
            title: tr.settings.suggestRepliesCount,
            stops: SettingKeys.suggestCountStops,
          ),
        ),
      ],
    );
  }
}

/// Settings > Image Generation: the model behind `image_generation`; off, the
/// tool is not offered.
class ImageSettings extends SettingsCategoryPage {
  const ImageSettings({super.key});

  @override
  SettingsCategory get category => SettingsCategory.images;

  @override
  List<SettingsSection> get sections => const [
    SettingsSection("images.generation", _ImageSection()),
  ];
}

class _ImageSection extends ConsumerWidget {
  const _ImageSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final picked =
        ref
            .watch(resolvedSettingsAtProvider(scopeOf(ref, _app).origin))
            .imageProviderId !=
        null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(context.tr.settings.imageGeneration),
        ScopedModel(
          keys: imageRole,
          at: _app,
          title: context.tr.settings.imageLlm,
          offLabel: context.tr.common.off,
          description: context.tr.settings.letsTheAgentMakeImages,
        ),
        EnabledRows(
          enabled: picked,
          child: ScopedLevels(
            setting: SettingKeys.imageQuality,
            at: _app,
            title: context.tr.settings.quality,
            stops: imageQualityLabels.said(context.tr),
            help: context.tr.settings.higherCostsMoreAndTakes,
          ),
        ),
      ],
    );
  }
}

/// The classifier travels with the mode because auto mode is unusable
/// without one.
Widget _agentHeader(BuildContext context) => SectionHeader(
  context.tr.chat.agent,
  description: context.tr.settings.theBuiltInAgentRunning,
);

class _ClassifierRow extends SettingsRowWidget {
  const _ClassifierRow();

  @override
  List<AdvancedValue> get values => const [AdvancedModel(classifierRole)];

  @override
  Widget build(BuildContext context, WidgetRef ref) => ScopedModel(
    keys: classifierRole,
    at: at,
    title: context.tr.settings.classifierLlm,
    offLabel: context.tr.common.off,
    description: context.tr.settings.classifiesCommandsAsSafeDangerous,
  );
}

class ApproveModeChoice extends OneSettingRow<ApproveMode> {
  const ApproveModeChoice({super.key, required this.at});

  @override
  final ScopeAddress at;

  @override
  Setting<ApproveMode> get setting => SettingKeys.approveMode;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scope = scopeOf(ref, at);
    final noClassifier =
        ref
            .watch(resolvedSettingsAtProvider(scope.origin))
            .classifierProviderId ==
        null;
    final auto = scope.resolve(SettingKeys.approveMode) == ApproveMode.auto;
    return ScopedChoice(
      setting: setting,
      at: at,
      title: context.tr.settings.runningCommands,
      options: approveModeLabels.said(context.tr),
      disabled: {if (noClassifier) ApproveMode.auto},
      description: !auto
          ? null
          : noClassifier
          ? context.tr.settings.noClassifierModelSetAuto
          : context.tr.settings.theClassifierCanAlsoRefuse,
    );
  }
}

Widget _turnsHeader(BuildContext context) =>
    SectionHeader(context.tr.settings.turns);

Widget _compactionHeader(BuildContext context) => SectionHeader(
  context.tr.settings.compaction,
  description: context.tr.settings.whatAChatDoesWhen,
);

class _RetriesRow extends OneSettingRow<int> {
  const _RetriesRow();

  @override
  Setting<int> get setting => SettingKeys.turnRetries;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tr = context.tr;
    final scope = scopeOf(ref, at);
    final retries = scope.resolve(setting)!;
    final retrying = retries > 0;
    void write(int value) =>
        guarded(context, () => scope.write(setting, value));
    return AdvancedRow(
      title: tr.settings.retryFailedTurns,
      values: values,
      at: at,
      child: LabelledField(
        label: tr.settings.retryFailedTurns,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SwitchListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 16),
              title: Text(tr.settings.automaticRetry),
              value: retrying,
              onChanged: (on) => write(on ? SettingKeys.defaultTurnRetries : 0),
            ),
            // Off stores 0, so the slider shows what on would start at.
            Slider(
              value: (retrying ? retries : SettingKeys.defaultTurnRetries)
                  .toDouble(),
              min: 1,
              max: SettingKeys.maxTurnRetries.toDouble(),
              divisions: SettingKeys.maxTurnRetries - 1,
              label: "$retries",
              onChanged: retrying ? (value) => write(value.round()) : null,
            ),
            mutedParagraph(
              context,
              retrying
                  ? tr.settings.carriedOnAutomaticallyUpToNTimes(n: retries)
                  : tr.settings.offAFailedTurnWaits,
            ),
          ],
        ),
      ),
    );
  }
}

/// Null is the backend's own default and Off removes the limit; Omada member
/// turns run under it too, and the round's own bound is the generations cap.
class MaxStepsRow extends OneSettingRow<int> {
  const MaxStepsRow({super.key, this.at = const AppAddress()});

  @override
  final ScopeAddress at;

  @override
  Setting<int> get setting => SettingKeys.turnMaxSteps;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tr = context.tr;
    return ScopedCount(
      setting: setting,
      at: at,
      title: tr.shell.maxStepsPerTurn,
      stops: SettingKeys.turnStepStops,
      unsetMeans: SettingKeys.defaultTurnMaxSteps,
      describe: (steps) =>
          steps == SettingKeys.turnMaxStepsOff ? tr.common.off : "$steps",
    );
  }
}

class _SubAgentDepthRow extends OneSettingRow<int> {
  const _SubAgentDepthRow();

  @override
  DefaultedSetting<int> get setting => SettingKeys.subAgentMaxDepth;

  @override
  Widget build(BuildContext context, WidgetRef ref) => ScopedCount(
    setting: setting,
    at: at,
    title: context.tr.settings.subAgentMaxDepth,
    stops: SettingKeys.subAgentDepthStops,
    unsetMeans: SettingKeys.defaultSubAgentMaxDepth,
  );
}

class _TotalContextRow extends OneSettingRow<int> {
  const _TotalContextRow();

  @override
  DefaultedSetting<int> get setting => SettingKeys.totalContext;

  @override
  Widget build(BuildContext context, WidgetRef ref) => AdvancedRow(
    title: context.tr.settings.totalContext,
    values: values,
    at: at,
    ownReset: true,
    child: _TokenCountTile(
      setting: setting,
      at: at,
      title: context.tr.settings.totalContext,
      hint: context.tr.settings.theMostContextAChat,
      min: SettingKeys.minTotalContext,
      max: SettingKeys.maxTotalContext,
    ),
  );
}

/// Off, a long chat grows until the provider refuses it.
class _AutoCompactRow extends SettingsRowWidget {
  const _AutoCompactRow();

  @override
  List<AdvancedValue> get values => const [
    AdvancedSetting(SettingKeys.autoCompact),
    AdvancedSetting(SettingKeys.autoCompactPercent),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tr = context.tr;
    final scope = scopeOf(ref, at);
    final compacting = scope.resolve(SettingKeys.autoCompact)!;
    final percent = scope.resolve(SettingKeys.autoCompactPercent)!;
    final total = scope.resolve(SettingKeys.totalContext)!;
    return AdvancedRow(
      title: tr.settings.autoCompact,
      values: values,
      at: at,
      ownReset: true,
      child: LabelledField(
        label: tr.settings.autoCompact,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ScopedSwitch(
              setting: SettingKeys.autoCompact,
              at: at,
              title: tr.settings.summarizeLongConversations,
            ),
            EnabledRows(
              enabled: compacting,
              child: ScopedCount(
                setting: SettingKeys.autoCompactPercent,
                at: at,
                title: tr.settings.compactAt,
                stops: SettingKeys.autoCompactPercentStops,
              ),
            ),
            mutedParagraph(
              context,
              compacting
                  ? tr.settings.whenAChatsContextReaches(
                      percent: percent,
                      total: inK(total),
                    )
                  : tr.settings.offALongChatGrows,
            ),
          ],
        ),
      ),
    );
  }
}

/// The number is always in use: off, it is what a model whose own limit is
/// not known is held to; on, it caps every model's reply. Codex builds its
/// own requests and offers no setting for their length.
class _ResponseLengthRow extends SettingsRowWidget {
  const _ResponseLengthRow();

  @override
  List<AdvancedValue> get values => const [
    AdvancedSetting(SettingKeys.capResponseLength),
    AdvancedSetting(SettingKeys.responseLength),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tr = context.tr;
    final scope = scopeOf(ref, at);
    final capped = scope.resolve(SettingKeys.capResponseLength)!;
    final length = scope.resolve(SettingKeys.responseLength)!;
    return AdvancedRow(
      title: tr.settings.maximumResponseLength,
      values: values,
      at: at,
      ownReset: true,
      child: LabelledField(
        label: tr.settings.maximumResponseLength,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ScopedSwitch(
              setting: SettingKeys.capResponseLength,
              at: at,
              title: tr.settings.applyAMaximumResponseLength,
            ),
            _TokenCountTile(
              setting: SettingKeys.responseLength,
              at: at,
              title: tr.settings.maximumResponseLength,
              hint: tr.settings.tokensAtLeastMin(
                min: SettingKeys.minResponseLength,
              ),
              min: SettingKeys.minResponseLength,
              max: SettingKeys.maxResponseLength,
              captioned: false,
            ),
            mutedParagraph(
              context,
              capped
                  ? tr.settings.everyReplyIsCutOff(length: inK(length))
                  : tr.settings.eachModelWritesUpTo(length: inK(length)),
            ),
          ],
        ),
      ),
    );
  }
}

/// A token count typed in a dialog rather than slid to, kept within [min]
/// and [max].
class _TokenCountTile extends ConsumerWidget {
  const _TokenCountTile({
    required this.setting,
    required this.at,
    required this.title,
    required this.hint,
    required this.min,
    required this.max,
    this.captioned = true,
    this.plain = false,
  });

  final DefaultedSetting<int> setting;
  final ScopeAddress at;
  final bool captioned;
  final String title;
  final String hint;
  final int min;
  final int max;

  /// Whether the number is a plain count rather than a number of tokens: a
  /// count of tool results reads as "3", not "3 tokens".
  final bool plain;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scope = scopeOf(ref, at);
    final value = scope.resolve(setting)!;
    return EnabledRows(
      enabled: changeableAt(scope, setting),
      child: PromptedRow(
        label: title,
        captioned: captioned,
        shown: plain
            ? "$value"
            : context.tr.settings.countTokens(count: inK(value)),
        subtitle: context.tr.settings.tapToChange,
        initial: "$value",
        hint: hint,
        reset: scope.resetOf(
          setting,
          title: title,
          write: (tokens) =>
              guarded(context, () => scope.write(setting, tokens)),
          describe: inK,
        ),
        onSaved: (text) async {
          final parsed = int.tryParse(text.replaceAll(",", "").trim());
          if (parsed == null) {
            return say(
              context,
              context.tr.settings.textIsNotANumber(text: text),
            );
          }
          await scope.write(setting, parsed.clamp(min, max));
        },
      ),
    );
  }
}

/// Off, every tool result stays in the context until the span it is in is
/// summarized.
class _ElideToolResultsRow extends SettingsRowWidget {
  const _ElideToolResultsRow();

  @override
  List<AdvancedValue> get values => const [
    AdvancedSetting(SettingKeys.elideToolResults),
    AdvancedSetting(SettingKeys.elideToolResultsKeep),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tr = context.tr;
    final scope = scopeOf(ref, at);
    final on = scope.resolve(SettingKeys.elideToolResults)!;
    final kept = scope.resolve(SettingKeys.elideToolResultsKeep)!;
    return AdvancedRow(
      title: tr.settings.elideOldToolResults,
      values: values,
      at: at,
      ownReset: true,
      child: LabelledField(
        label: tr.settings.elideOldToolResults,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ScopedSwitch(
              setting: SettingKeys.elideToolResults,
              at: at,
              title: tr.settings.dropOldToolResults,
            ),
            EnabledRows(
              enabled: on,
              child: _TokenCountTile(
                setting: SettingKeys.elideToolResultsKeep,
                at: at,
                title: tr.settings.toolResultsKept,
                hint: tr.settings.howManyNewestToolResults,
                min: 0,
                max: SettingKeys.maxElideToolResultsKeep,
                captioned: false,
                plain: true,
              ),
            ),
            mutedParagraph(
              context,
              on
                  ? tr.settings.olderResultsReadAsANote(kept: kept)
                  : tr.settings.offEveryToolResultStays,
            ),
          ],
        ),
      ),
    );
  }
}

/// The user's own recent messages a summary keeps word for word above itself.
class _RecentUserTurnsRow extends OneSettingRow<int> {
  const _RecentUserTurnsRow();

  @override
  DefaultedSetting<int> get setting => SettingKeys.userTailTokens;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tr = context.tr;
    final tokens = scopeOf(ref, at).resolve(setting)!;
    return AdvancedRow(
      title: tr.settings.recentUserMessagesKept,
      values: values,
      at: at,
      ownReset: true,
      child: LabelledField(
        label: tr.settings.recentUserMessagesKept,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _TokenCountTile(
              setting: setting,
              at: at,
              title: tr.settings.recentUserMessagesKept,
              hint: tr.settings.howManyTokensOfYour,
              min: 0,
              max: SettingKeys.maxUserTailTokens,
              captioned: false,
            ),
            mutedParagraph(
              context,
              tokens == 0
                  ? tr.settings.offTheSummaryStands
                  : tr.settings.theNewestOfYourMessages(tokens: inK(tokens)),
            ),
          ],
        ),
      ),
    );
  }
}
