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
  title: tr("LLM"),
  nullLabel: tr(noneOptionLabel),
);

/// What names a new chat.
ScopedModel titleModelField(Translation tr) => ScopedModel(
  keys: (
    provider: SettingKeys.titleProviderId,
    model: SettingKeys.titleModelId,
  ),
  at: _app,
  title: tr("Title LLM"),
  nullLabel: tr("Off"),
  defaultOf: LlmProviderConfig.lightDefaultOf,
  role: ModelRole.shortAsk,
  description: tr(
    "Names a chat from its first message. Off, chats "
    "stay \"New chat\" until you rename them.",
  ),
);

/// Settings > LLMs: what a new chat is answered by and what names it, how
/// long it thinks, the agent's command gate, and how a turn is bounded.
class LlmSettings extends StatelessWidget {
  const LlmSettings({super.key});

  @override
  Widget build(BuildContext context) => ListView(
    children: [
      SectionHeader(context.tr("New chats")),
      newChatModelField(context.tr),
      titleModelField(context.tr),
      ScopedLevels(
        setting: SettingKeys.reasoningEffort,
        at: _app,
        title: context.tr("Thinking"),
        stops: context.tr.labels(reasoningEffortLabels),
        help: context.tr(
          "How long a model that reasons thinks before it answers; longer "
          "is slower and costs more. Models that do not reason are sent "
          "nothing.",
        ),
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
        SectionHeader(context.tr("Image generation")),
        ScopedModel(
          keys: (
            provider: SettingKeys.imageProviderId,
            model: SettingKeys.imageModelId,
          ),
          at: _app,
          title: context.tr("Image LLM"),
          nullLabel: context.tr("Off"),
          defaultOf: (config) => providerOf(config).imageModel,
          role: ModelRole.image,
          description: context.tr(
            "Lets the agent make images, shown in the chat. "
            "Each one is a paid request to the image model. OpenAI, "
            "Google and OpenRouter have defaults.",
          ),
        ),
        EnabledRows(
          enabled: picked,
          child: ScopedLevels(
            setting: SettingKeys.imageQuality,
            at: _app,
            title: context.tr("Quality"),
            stops: context.tr.labels(imageQualityLabels),
            help: context.tr(
              "Higher costs more and takes longer. Some providers may not "
              "accept a quality setting, and it may have no effect.",
            ),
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
              context.tr("Agent"),
              description: context.tr(
                "The built-in agent, running inside Entoli. It calls the "
                "model itself and runs its commands in the chat's "
                "workspace.",
              ),
            ),
          ],
        ),
      ),
      const ApproveModeChoice(at: _app),
      ScopedModel(
        keys: classifierRole,
        at: _app,
        title: context.tr("Classifier LLM"),
        nullLabel: context.tr("Off"),
        defaultOf: LlmProviderConfig.lightDefaultOf,
        role: ModelRole.shortAsk,
        description: context.tr(
          "Classifies commands as safe, dangerous, or "
          "uncertain. Off, auto mode asks for every command.",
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
      title: context.tr("Running commands"),
      options: context.tr.labels(approveModeLabels),
      disabled: {if (noClassifier) ApproveMode.auto},
      description: !auto
          ? null
          : noClassifier
          ? context.tr(
              "No classifier model set — auto mode will ask for every command.",
            )
          : context.tr(
              "The classifier can also refuse a command outright, without "
              "asking you. Reads and writes inside the chat's workspace "
              "pass; anything past it waits for you. After several "
              "escalations in a turn, the rest of the turn asks.",
            ),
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
            children: [const Divider(), SectionHeader(context.tr("Turns"))],
          ),
        ),
        // Off is the switch; the slider is the count.
        AdvancedRow(
          title: context.tr("Retry failed turns"),
          values: const [AdvancedSetting(SettingKeys.turnRetries)],
          at: _app,
          child: LabelledField(
            label: context.tr("Retry failed turns"),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SwitchListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                  title: Text(context.tr("Automatic retry")),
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
                          "Carried on automatically up to {n} time when a "
                              "connection drops or the provider fails.",
                          "Carried on automatically up to {n} times when a "
                              "connection drops or the provider fails.",
                        )
                      : context.tr(
                          "Off, a failed turn waits for you to press Continue.",
                        ),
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
          title: context.tr("Max steps per turn"),
          stops: SettingKeys.turnStepStops,
          unsetMeans: SettingKeys.defaultTurnMaxSteps,
        ),
        AdvancedRow(
          title: context.tr("Total Context"),
          values: const [AdvancedSetting(SettingKeys.totalContext)],
          at: _app,
          ownReset: true,
          child: _TokenCountTile(
            setting: SettingKeys.totalContext,
            title: context.tr("Total Context"),
            hint: context.tr(
              "The most context a chat grows to before it compacts, in "
              "tokens",
            ),
            min: SettingKeys.minTotalContext,
            max: SettingKeys.maxTotalContext,
          ),
        ),
        // Off, a long chat grows until the provider refuses it.
        AdvancedRow(
          title: context.tr("Auto-compact"),
          values: const [
            AdvancedSetting(SettingKeys.autoCompact),
            AdvancedSetting(SettingKeys.autoCompactPercent),
          ],
          at: _app,
          ownReset: true,
          child: LabelledField(
            label: context.tr("Auto-compact"),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ScopedSwitch(
                  setting: SettingKeys.autoCompact,
                  at: _app,
                  title: context.tr("Summarize long conversations"),
                ),
                EnabledRows(
                  enabled: compacting,
                  child: ScopedCount(
                    setting: SettingKeys.autoCompactPercent,
                    at: _app,
                    title: context.tr("Compact at"),
                    stops: SettingKeys.autoCompactPercentStops,
                  ),
                ),
                mutedParagraph(
                  context,
                  compacting
                      ? context.tr(
                          "When a chat's context reaches {percent}% of "
                          "{total} tokens — the Total Context above "
                          "— the earlier part of it is summarized for the "
                          "model; the conversation you read is unchanged. "
                          "/compact does it by hand.",
                          {"percent": percent, "total": inK(total)},
                        )
                      : context.tr(
                          "Off, a long chat grows until the provider refuses "
                          "it. /compact still summarizes it by hand.",
                        ),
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
          title: context.tr("Maximum response length"),
          values: const [
            AdvancedSetting(SettingKeys.capResponseLength),
            AdvancedSetting(SettingKeys.responseLength),
          ],
          at: _app,
          ownReset: true,
          child: LabelledField(
            label: context.tr("Maximum response length"),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ScopedSwitch(
                  setting: SettingKeys.capResponseLength,
                  at: _app,
                  title: context.tr("Apply a maximum response length"),
                ),
                _TokenCountTile(
                  setting: SettingKeys.responseLength,
                  title: context.tr("Maximum response length"),
                  hint: context.tr("Tokens, at least {min}", {
                    "min": SettingKeys.minResponseLength,
                  }),
                  min: SettingKeys.minResponseLength,
                  max: SettingKeys.maxResponseLength,
                  captioned: false,
                ),
                mutedParagraph(
                  context,
                  capped
                      ? context.tr(
                          "Every reply is cut off at {length} tokens, "
                          "whatever the model could write. Not applied to "
                          "Codex CLI, which sets its own.",
                          {"length": inK(length)},
                        )
                      : context.tr(
                          "Each model writes up to its own limit. {length} "
                          "tokens is used for a model whose limit isn't "
                          "known.",
                          {"length": inK(length)},
                        ),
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
      shown: context.tr("{count} tokens", {"count": inK(value)}),
      subtitle: context.tr("Tap to change"),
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
            context.tr("\"{text}\" is not a number.", {"text": text}),
          );
        }
        await scope.write(setting, parsed.clamp(min, max));
      },
    );
  }
}
