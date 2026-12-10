import "package:entoli_core/model/l10n/phrases.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/formatting.dart" show inK;
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/llm_provider.dart";
import "package:entoli_core/model/model_options.dart";
import "package:entoli_core/model/permission.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/settings/setting.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/busy.dart";
import "package:entoli_core/view/widgets/dialogs.dart";

import "../../app/model_role.dart";
import "../../app/settings/advanced.dart";
import "../../app/settings/model_roles.dart" show classifierRole;
import "../../app/settings/scope.dart";
import "../../core/l10n/phrases.dart";
import "../../data/builtin/llm/providers/presets.dart" show providerOf;
import "../widgets/enabled_rows.dart";
import "../widgets/prompted_row.dart";
import "../widgets/resettable_field.dart";
import "../widgets/section_header.dart";
import "advanced_row.dart";
import "scoped.dart";

const _app = AppAddress();

/// What answers a new chat. A live reference, not a snapshot: retargeting it
/// retargets every chat that pinned nothing.
ScopedModel newChatModelField(Translation tr) => ScopedModel(
  keys: (
    provider: SettingKeys.defaultProviderId,
    model: SettingKeys.defaultModelId,
  ),
  at: _app,
  title: tr(ChatPhrase.llm),
  nullLabel: tr(noneOptionLabel),
);

/// What names a new chat.
ScopedModel titleModelField(Translation tr) => ScopedModel(
  keys: (
    provider: SettingKeys.titleProviderId,
    model: SettingKeys.titleModelId,
  ),
  at: _app,
  title: tr(SettingsPhrase.titleLlm),
  nullLabel: tr(CommonPhrase.off),
  defaultOf: LlmProviderConfig.lightDefaultOf,
  role: ModelRole.shortAsk,
  description: tr(SettingsPhrase.namesAChatFromIts),
);

/// Settings > LLMs: what a new chat is answered by and what names it, how
/// long it thinks, the agent's command gate, and how a turn is bounded.
class LlmSettings extends StatelessWidget {
  const LlmSettings({super.key});

  @override
  Widget build(BuildContext context) => ListView(
    children: [
      SectionHeader(context.tr(SettingsPhrase.newChats)),
      newChatModelField(context.tr),
      titleModelField(context.tr),
      ScopedLevels(
        setting: SettingKeys.reasoningEffort,
        at: _app,
        title: context.tr(TranscriptPhrase.thinking),
        stops: context.tr.labels(reasoningEffortLabels),
        help: context.tr(SettingsPhrase.howLongAModelThat),
      ),
      const _AgentSection(),
      const _TurnsSection(),
    ],
  );
}

/// Settings > Image Generation: the model behind the agent's
/// `image_generation` tool. Off, the tool is not offered at all.
class ImageSettings extends ConsumerWidget {
  const ImageSettings({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final picked =
        scopeOf(ref, _app).resolve(SettingKeys.imageProviderId) != null;
    return ListView(
      children: [
        SectionHeader(context.tr(SettingsPhrase.imageGeneration)),
        ScopedModel(
          keys: (
            provider: SettingKeys.imageProviderId,
            model: SettingKeys.imageModelId,
          ),
          at: _app,
          title: context.tr(SettingsPhrase.imageLlm),
          nullLabel: context.tr(CommonPhrase.off),
          defaultOf: (config) => providerOf(config).imageModel,
          role: ModelRole.image,
          description: context.tr(SettingsPhrase.letsTheAgentMakeImages),
        ),
        EnabledRows(
          enabled: picked,
          child: ScopedLevels(
            setting: SettingKeys.imageQuality,
            at: _app,
            title: context.tr(SettingsPhrase.quality),
            stops: context.tr.labels(imageQualityLabels),
            help: context.tr(SettingsPhrase.higherCostsMoreAndTakes),
          ),
        ),
      ],
    );
  }
}

/// The built-in agent's command gate. The classifier travels with the mode
/// because auto mode is unusable without one.
class _AgentSection extends ConsumerWidget {
  const _AgentSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      AdvancedHeader(
        values: [
          const AdvancedSetting(SettingKeys.approveMode),
          advancedModelOf(ref, classifierRole),
        ],
        at: _app,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Divider(),
            SectionHeader(
              context.tr(ChatPhrase.agent),
              description: context.tr(SettingsPhrase.theBuiltInAgentRunning),
            ),
          ],
        ),
      ),
      const ApproveModeChoice(at: _app),
      ScopedModel(
        keys: classifierRole,
        at: _app,
        title: context.tr(SettingsPhrase.classifierLlm),
        nullLabel: context.tr(CommonPhrase.off),
        defaultOf: LlmProviderConfig.lightDefaultOf,
        role: ModelRole.shortAsk,
        description: context.tr(
          SettingsPhrase.classifiesCommandsAsSafeDangerous,
        ),
      ),
    ],
  );
}

/// Whether a command waits for the user, at [at]: the app's answer, or a
/// chat's own.
class ApproveModeChoice extends ConsumerWidget {
  const ApproveModeChoice({super.key, required this.at});

  final ScopeAddress at;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scope = scopeOf(ref, at);
    final noClassifier =
        scope.resolve(SettingKeys.classifierProviderId) == null;
    final auto = scope.resolve(SettingKeys.approveMode) == ApproveMode.auto;
    return ScopedChoice(
      setting: SettingKeys.approveMode,
      at: at,
      title: context.tr(SettingsPhrase.runningCommands),
      options: context.tr.labels(approveModeLabels),
      disabled: {if (noClassifier) ApproveMode.auto},
      description: !auto
          ? null
          : noClassifier
          ? context.tr(SettingsPhrase.noClassifierModelSetAuto)
          : context.tr(SettingsPhrase.theClassifierCanAlsoRefuse),
    );
  }
}

/// How a turn runs and is bounded: the retry rounds, the step limit, the
/// context window the auto-compact threshold reads against and acts at, and
/// how long a reply may be.
class _TurnsSection extends ConsumerWidget {
  const _TurnsSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scope = scopeOf(ref, _app);
    void write<T extends Object>(Setting<T> setting, T? value) =>
        guarded(context, () => scope.write(setting, value));

    final retries = scope.resolve(SettingKeys.turnRetries)!;
    final retrying = retries > 0;
    final compacting = scope.resolve(SettingKeys.autoCompact)!;
    final percent = scope.resolve(SettingKeys.autoCompactPercent)!;
    final total = scope.resolve(SettingKeys.totalContext)!;
    final capped = scope.resolve(SettingKeys.capResponseLength)!;
    final length = scope.resolve(SettingKeys.responseLength)!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AdvancedHeader(
          values: [
            const AdvancedSetting(SettingKeys.turnRetries),
            const AdvancedSetting(SettingKeys.turnMaxSteps),
            const AdvancedSetting(SettingKeys.totalContext),
            const AdvancedSetting(SettingKeys.autoCompact),
            const AdvancedSetting(SettingKeys.autoCompactPercent),
            const AdvancedSetting(SettingKeys.capResponseLength),
            const AdvancedSetting(SettingKeys.responseLength),
          ],
          at: _app,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Divider(),
              SectionHeader(context.tr(SettingsPhrase.turns)),
            ],
          ),
        ),
        // Off is the switch; the slider is the count.
        AdvancedRow(
          title: context.tr(SettingsPhrase.retryFailedTurns),
          values: const [AdvancedSetting(SettingKeys.turnRetries)],
          at: _app,
          child: LabelledField(
            label: context.tr(SettingsPhrase.retryFailedTurns),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SwitchListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                  title: Text(context.tr(SettingsPhrase.automaticRetry)),
                  value: retrying,
                  onChanged: (on) => write(
                    SettingKeys.turnRetries,
                    on ? SettingKeys.defaultTurnRetries : 0,
                  ),
                ),
                // Off stores 0, so the slider shows what on would start at.
                Slider(
                  value: (retrying ? retries : SettingKeys.defaultTurnRetries)
                      .toDouble(),
                  min: 1,
                  max: SettingKeys.maxTurnRetries.toDouble(),
                  divisions: SettingKeys.maxTurnRetries - 1,
                  label: "$retries",
                  onChanged: retrying
                      ? (value) => write(SettingKeys.turnRetries, value.round())
                      : null,
                ),
                mutedParagraph(
                  context,
                  retrying
                      ? context.tr.count(
                          retries,
                          SettingsPhrase.carriedOnAutomaticallyUpToNTime,
                          SettingsPhrase.carriedOnAutomaticallyUpToNTimes,
                        )
                      : context.tr(SettingsPhrase.offAFailedTurnWaits),
                ),
              ],
            ),
          ),
        ),
        // Null is the backend's own default; Omada member turns run under it
        // too, and the round's own bound is the generations cap.
        ScopedCount(
          setting: SettingKeys.turnMaxSteps,
          at: _app,
          title: context.tr(ShellPhrase.maxStepsPerTurn),
          stops: SettingKeys.turnStepStops,
          unsetMeans: SettingKeys.defaultTurnMaxSteps,
        ),
        AdvancedRow(
          title: context.tr(SettingsPhrase.totalContext),
          values: const [AdvancedSetting(SettingKeys.totalContext)],
          at: _app,
          ownReset: true,
          child: _TokenCountTile(
            setting: SettingKeys.totalContext,
            title: context.tr(SettingsPhrase.totalContext),
            hint: context.tr(SettingsPhrase.theMostContextAChat),
            min: SettingKeys.minTotalContext,
            max: SettingKeys.maxTotalContext,
          ),
        ),
        // Off, a long chat grows until the provider refuses it.
        AdvancedRow(
          title: context.tr(SettingsPhrase.autoCompact),
          values: const [
            AdvancedSetting(SettingKeys.autoCompact),
            AdvancedSetting(SettingKeys.autoCompactPercent),
          ],
          at: _app,
          ownReset: true,
          child: LabelledField(
            label: context.tr(SettingsPhrase.autoCompact),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ScopedSwitch(
                  setting: SettingKeys.autoCompact,
                  at: _app,
                  title: context.tr(SettingsPhrase.summarizeLongConversations),
                ),
                EnabledRows(
                  enabled: compacting,
                  child: ScopedCount(
                    setting: SettingKeys.autoCompactPercent,
                    at: _app,
                    title: context.tr(SettingsPhrase.compactAt),
                    stops: SettingKeys.autoCompactPercentStops,
                  ),
                ),
                mutedParagraph(
                  context,
                  compacting
                      ? context.tr(SettingsPhrase.whenAChatsContextReaches, {
                          "percent": percent,
                          "total": inK(total),
                        })
                      : context.tr(SettingsPhrase.offALongChatGrows),
                ),
              ],
            ),
          ),
        ),
        // The number is always in use: off, it is what a model whose own
        // limit is not known is held to; on, it caps every model's reply.
        // Codex builds its own requests and offers no setting for their
        // length.
        AdvancedRow(
          title: context.tr(SettingsPhrase.maximumResponseLength),
          values: const [
            AdvancedSetting(SettingKeys.capResponseLength),
            AdvancedSetting(SettingKeys.responseLength),
          ],
          at: _app,
          ownReset: true,
          child: LabelledField(
            label: context.tr(SettingsPhrase.maximumResponseLength),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ScopedSwitch(
                  setting: SettingKeys.capResponseLength,
                  at: _app,
                  title: context.tr(SettingsPhrase.applyAMaximumResponseLength),
                ),
                _TokenCountTile(
                  setting: SettingKeys.responseLength,
                  title: context.tr(SettingsPhrase.maximumResponseLength),
                  hint: context.tr(SettingsPhrase.tokensAtLeastMin, {
                    "min": SettingKeys.minResponseLength,
                  }),
                  min: SettingKeys.minResponseLength,
                  max: SettingKeys.maxResponseLength,
                  captioned: false,
                ),
                mutedParagraph(
                  context,
                  capped
                      ? context.tr(SettingsPhrase.everyReplyIsCutOff, {
                          "length": inK(length),
                        })
                      : context.tr(SettingsPhrase.eachModelWritesUpTo, {
                          "length": inK(length),
                        }),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// A token count over [setting] at the app's level, typed in a dialog
/// rather than slid to — a value set occasionally — and kept within [min]
/// and [max].
class _TokenCountTile extends ConsumerWidget {
  const _TokenCountTile({
    required this.setting,
    required this.title,
    required this.hint,
    required this.min,
    required this.max,
    this.captioned = true,
  });

  final DefaultedSetting<int> setting;
  final bool captioned;
  final String title;
  final String hint;
  final int min;
  final int max;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scope = scopeOf(ref, _app);
    final value = scope.resolve(setting)!;
    return PromptedRow(
      label: title,
      captioned: captioned,
      shown: context.tr(SettingsPhrase.countTokens, {"count": inK(value)}),
      subtitle: context.tr(SettingsPhrase.tapToChange),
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
          return say(
            context,
            context.tr(SettingsPhrase.textIsNotANumber, {"text": text}),
          );
        }
        await scope.write(setting, parsed.clamp(min, max));
      },
    );
  }
}
