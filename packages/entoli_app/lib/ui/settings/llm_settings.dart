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
import "../../providers.dart" show resolvedSettingsProvider;
import "../widgets/enabled_rows.dart";
import "../widgets/prompted_row.dart";
import "../widgets/resettable_field.dart";
import "../widgets/section_header.dart";
import "advanced_row.dart";
import "scoped.dart";
import "settings_category.dart";
import "settings_part_page.dart";

const _app = AppAddress();

/// What answers a new chat. A live reference, not a snapshot: retargeting it
/// retargets every chat that pinned nothing.
ScopedModel newChatModelField(Translations tr) => ScopedModel(
  keys: defaultRole,
  at: _app,
  title: tr.chat.llm,
  offLabel: noneOptionLabel.said(tr),
);

/// What names a new chat.
ScopedModel titleModelField(Translations tr) => ScopedModel(
  keys: titleRole,
  at: _app,
  title: tr.settings.titleLlm,
  offLabel: tr.common.off,
  description: tr.settings.namesAChatFromIts,
);

/// Settings > LLMs: what a new chat is answered by and what names it, how
/// long it thinks, the agent's command gate, and how a turn is bounded.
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
      rows: [
        _RetriesRow(),
        _MaxStepsRow(),
        _TotalContextRow(),
        _AutoCompactRow(),
        _ResponseLengthRow(),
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

/// What suggests replies under an answer, and how many at most.
class _SuggestRows extends ConsumerWidget {
  const _SuggestRows();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tr = context.tr;
    final on = ref.watch(resolvedSettingsProvider).suggestProviderId != null;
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

/// Settings > Image Generation: the model behind the agent's
/// `image_generation` tool. Off, the tool is not offered at all.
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
    final picked = ref.watch(resolvedSettingsProvider).imageProviderId != null;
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

/// The built-in agent's command gate. The classifier travels with the mode
/// because auto mode is unusable without one.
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

/// Whether a command waits for the user, at [at]: the app's answer, or a
/// chat's own.
class ApproveModeChoice extends OneSettingRow<ApproveMode> {
  const ApproveModeChoice({super.key, required this.at});

  @override
  final ScopeAddress at;

  @override
  Setting<ApproveMode> get setting => SettingKeys.approveMode;

  @override
  Widget build(BuildContext context, WidgetRef ref) => ApproveModeField(
    setting: setting,
    at: at,
    title: context.tr.settings.runningCommands,
  );
}

/// An [ApproveMode] at [at], whichever gate it is: the agent's commands, or
/// Cephalon's actions. Auto is off with no classifier to judge, and says so.
class ApproveModeField extends ConsumerWidget {
  const ApproveModeField({
    super.key,
    required this.setting,
    required this.at,
    required this.title,
    this.description,
    this.classified = true,
  });

  final Setting<ApproveMode> setting;
  final ScopeAddress at;
  final String title;

  /// Said under it where auto has nothing to add.
  final String? description;

  /// False where no classifier judges what it gates, so auto asks like ask.
  final bool classified;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scope = scopeOf(ref, at);
    final noClassifier =
        !classified ||
        ref.watch(resolvedSettingsProvider).classifierProviderId == null;
    final auto = scope.resolve(setting) == ApproveMode.auto;
    return ScopedChoice(
      setting: setting,
      at: at,
      title: title,
      options: approveModeLabels.said(context.tr),
      disabled: {if (noClassifier) ApproveMode.auto},
      description: !auto
          ? description
          : !classified
          ? context.tr.settings.autoAsksWithoutClassifier
          : noClassifier
          ? context.tr.settings.noClassifierModelSetAuto
          : context.tr.settings.theClassifierCanAlsoRefuse,
    );
  }
}

/// How a turn runs and is bounded: the retry rounds, the step limit, the
/// context window the auto-compact threshold reads against and acts at, and
/// how long a reply may be.
Widget _turnsHeader(BuildContext context) =>
    SectionHeader(context.tr.settings.turns);

/// Off is the switch; the slider is the count.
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

/// Null is the backend's own default; Omada member turns run under it too,
/// and the round's own bound is the generations cap.
class _MaxStepsRow extends OneSettingRow<int> {
  const _MaxStepsRow();

  @override
  Setting<int> get setting => SettingKeys.turnMaxSteps;

  @override
  Widget build(BuildContext context, WidgetRef ref) => ScopedCount(
    setting: setting,
    at: at,
    title: context.tr.shell.maxStepsPerTurn,
    stops: SettingKeys.turnStepStops,
    unsetMeans: SettingKeys.defaultTurnMaxSteps,
  );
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

/// A token count over [setting] at the app's level, typed in a dialog
/// rather than slid to — a value set occasionally — and kept within [min]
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
  });

  final DefaultedSetting<int> setting;
  final ScopeAddress at;
  final bool captioned;
  final String title;
  final String hint;
  final int min;
  final int max;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scope = scopeOf(ref, at);
    final value = scope.resolve(setting)!;
    return PromptedRow(
      label: title,
      captioned: captioned,
      shown: context.tr.settings.countTokens(count: inK(value)),
      subtitle: context.tr.settings.tapToChange,
      initial: "$value",
      hint: hint,
      reset: scope.resetOf(
        setting,
        title: title,
        write: (tokens) => guarded(context, () => scope.write(setting, tokens)),
        describe: inK,
      ),
      onSaved: (text) async {
        final parsed = int.tryParse(text.replaceAll(",", "").trim());
        if (parsed == null) {
          return say(context, context.tr.settings.textIsNotANumber(text: text));
        }
        await scope.write(setting, parsed.clamp(min, max));
      },
    );
  }
}
