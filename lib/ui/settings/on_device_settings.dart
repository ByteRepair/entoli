import "package:collection/collection.dart";
import "package:entoli_core/model/l10n/phrases.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/formatting.dart";
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/installable.dart";
import "package:entoli_core/model/local_llm.dart";
import "package:entoli_core/model/local_model.dart";
import "package:entoli_core/model/local_model_store.dart";
import "package:entoli_core/model/model_budget.dart";
import "package:entoli_core/model/voice_model.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/voice_model_store.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/busy.dart";
import "package:entoli_core/view/widgets/page_bar.dart";

import "../../app/downloads/model_downloads.dart";
import "../../app/settings/advanced.dart";
import "../../app/settings/on_device.dart";
import "../../app/settings/scope.dart" show AppAddress;
import "../../core/l10n/phrases.dart";
import "../../data/local/local_engine.dart" show LocalControl;
import "../../data/local/local_instance.dart" show LocalUsage;
import "../../providers.dart";
import "../widgets/add_button_row.dart";
import "../widgets/catalog.dart";
import "../widgets/resettable_field.dart";
import "../widgets/section_header.dart";
import "../widgets/segmented_meter.dart";
import "../widgets/opener_row.dart";
import "advanced_row.dart";
import "scoped.dart";

/// The On-device category: what is loaded first, since it is what is most
/// often come here for, then the row to how text models run, then every
/// model this device can download. A kind nothing here can run is left off:
/// text models where the build has no server, voice models where the
/// platform has no sherpa.
class OnDeviceSection extends ConsumerWidget {
  const OnDeviceSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final engine = ref.watch(localEngineProvider);
    final voices = ref.watch(voiceProvider).hasModelCatalog;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (engine.available) ...[
          const _RunningModels(),
          AdvancedRow(
            title: context.tr(ModelsPhrase.llmSettings),
            values: const [
              AdvancedSetting(SettingKeys.maxLocalModels),
              AdvancedSetting(SettingKeys.localModelDevice),
              AdvancedSetting(SettingKeys.localModelContext),
              AdvancedSetting(SettingKeys.localModelPrefill),
              AdvancedSetting(SettingKeys.localModelThreads),
              AdvancedSetting(SettingKeys.localModelKvCachePrompts),
            ],
            at: const AppAddress(),
            child: Column(
              children: [
                OpenerRow(
                  title: context.tr(ModelsPhrase.llmSettings),
                  subtitle: context.tr(ModelsPhrase.hardwareContextAndCaching),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const LocalLlmSettingsPage(),
                    ),
                  ),
                ),
                const Divider(),
              ],
            ),
          ),
          const _TextModels(),
        ] else if (engine.missingFromBuild)
          SectionHeader(
            context.tr(ModelsPhrase.textModels),
            description: context.tr(ModelsPhrase.thisBuildCarriesNoModel),
          ),
        if (voices) ...[
          const Divider(),
          const _VoiceModels.recognition(),
          const Divider(),
          const _VoiceModels.speech(),
        ],
      ],
    );
  }
}

/// What is loaded right now: the one thing on the page that changes without
/// being touched. Loading takes the better part of a minute, nothing here
/// started it, and a model that will not fit says so here and nowhere else.
class _RunningModels extends ConsumerWidget {
  const _RunningModels();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final running = ref.watch(localLlmStateProvider);
    final usage = ref.watch(runningUsageProvider);
    final total = usage?.total;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // What the models take up together: the model host's whole footprint
        // on a Mac, where several share it, and elsewhere the rows added up.
        SectionHeader(
          context.tr(ModelsPhrase.runningModels),
          description: total == null
              ? null
              : context.tr(ModelsPhrase.sizeInMemory, {
                  "size": formatSize(total),
                }),
        ),
        if (usage != null) _MemoryBar(usage),
        const _Prefilling(),
        if (running.isEmpty)
          ListTile(
            title: Text(context.tr(ModelsPhrase.nothingLoaded)),
            subtitle: Text(context.tr(ModelsPhrase.theFirstChatToAsk)),
          )
        else ...[
          for (final state in running)
            _RunningRow(
              state,
              usage?.each[state.modelId],
              key: ValueKey(state.modelId),
            ),
          ListTile(
            title: Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                style: TextButton.styleFrom(padding: EdgeInsets.zero),
                onPressed: () => guarded(
                  context,
                  () => ref.read(localEngineProvider).stopAll(),
                ),
                child: Text(context.tr(ModelsPhrase.unloadAll)),
              ),
            ),
            subtitle: Text(context.tr(ModelsPhrase.freesWhatEveryLoadedModel)),
          ),
        ],
      ],
    );
  }
}

/// The device's memory as one bar, loaded or not: each running model the
/// space it takes, a line at the models' limit, and under it the readings
/// the whole was measured from, so a catalog that offers nothing shows why.
class _MemoryBar extends ConsumerWidget {
  const _MemoryBar(this.usage);

  final RunningUsage usage;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final engine = ref.watch(localEngineProvider);
    // The launch's whole and limit, the catalog's own; the live readings go
    // under it.
    final device = usage.device ?? engine.launch;
    final whole = (engine.launch ?? usage.device)?.total;
    if (device == null || whole == null || whole <= 0) {
      return const SizedBox.shrink();
    }
    final limit = engine.budget.bytes;
    final c = Theme.of(context).colorScheme;
    final colours = [c.primary, c.tertiary, c.secondary];
    final each = usage.each.entries.toList();
    final sum = each.fold(0, (total, e) => total + e.value.bytes);
    // Where the models share one process, what no row counts: its runtime.
    final shared = (usage.total ?? sum) - sum;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: SegmentedMeter(
        mark: limit == null
            ? null
            : MeterMark(
                limit / whole,
                context.tr(ModelsPhrase.modelLimitSize, {
                  "size": formatSize(limit),
                }),
              ),
        segments: [
          for (final (i, e) in each.indexed)
            MeterSegment(
              engine.nameOf(e.key),
              formatSize(e.value.bytes),
              e.value.bytes / whole,
              colours[i % colours.length],
            ),
          if (shared > 0)
            MeterSegment(
              context.tr(ModelsPhrase.sharedRuntime),
              formatSize(shared),
              shared / whole,
              c.outline,
            ),
        ],
        readings: [
          for (final r in device.readings)
            MeterReading(context.tr(r.label), formatSize(r.bytes)),
        ],
      ),
    );
  }
}

/// The warm-up in progress, drawn only while there is one. Its own row
/// rather than a line on a model's, because a model can be warming before
/// any chat has loaded one.
class _Prefilling extends ConsumerWidget {
  const _Prefilling();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(localPrefillStateProvider);
    if (state == null) return const SizedBox.shrink();
    final pct = switch (state.fraction) {
      final fraction? => " · ${(fraction * 100).round()}%",
      null => "",
    };
    return ListTile(
      leading: const SizedBox.square(
        dimension: 20,
        child: CircularProgressIndicator(strokeWidth: 2),
      ),
      title: Text(
        context.tr(ModelsPhrase.prefillingName, {"name": state.name}),
      ),
      subtitle: Text(
        context.tr(ModelsPhrase.warmingItsSystemPromptSo, {"pct": pct}),
      ),
    );
  }
}

/// One loaded model: where it answers, what it takes up, and its own Unload.
class _RunningRow extends ConsumerWidget {
  const _RunningRow(this.state, this.usage, {super.key});

  final LocalLlmState state;

  /// What it takes up, where that has been measured.
  final LocalUsage? usage;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final engine = ref.watch(localEngineProvider);
    final name = engine.nameOf(state.modelId);
    final usage = this.usage;
    // One model let go of, the rest left loaded; a load still under way or
    // one that failed is cleared the same way, so no row is stuck.
    final stop = IconButton(
      icon: const Icon(Icons.stop_circle_outlined),
      tooltip: context.tr(ModelsPhrase.unloadName, {"name": name}),
      onPressed: () => guarded(context, () => engine.stop(state.modelId)),
    );
    return switch (state.phase) {
      LocalLlmPhase.starting => ListTile(
        leading: const SizedBox.square(
          dimension: 20,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
        title: Text(context.tr(ModelsPhrase.loadingName, {"name": name})),
        subtitle: Text(context.tr(ModelsPhrase.aChatSentBeforeThis)),
        trailing: stop,
      ),
      LocalLlmPhase.ready => ListTile(
        leading: Icon(
          Icons.check_circle_outline,
          color: theme.colorScheme.primary,
        ),
        title: Text(name),
        subtitle: Text(
          [
            answeringOn(state.device, context.tr),
            if (state.contextLength case final length?)
              context.tr(ModelsPhrase.nTokensOfContext, {
                "n": tokenCount(length),
              }),
            if (usage != null)
              context.tr(ModelsPhrase.sizeInMemory, {
                "size": formatSize(usage.bytes),
              }),
            if (usage?.tokens case final tokens? when tokens > 0)
              context.tr(ModelsPhrase.nTokensCached, {"n": tokenCount(tokens)}),
          ].join(" · "),
        ),
        trailing: stop,
      ),
      LocalLlmPhase.failed => ListTile(
        isThreeLine: true,
        leading: Icon(Icons.error_outline, color: theme.colorScheme.error),
        title: Text(context.tr(ModelsPhrase.nameWouldNotLoad, {"name": name})),
        subtitle: Text(
          state.failure ?? "",
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.error,
          ),
        ),
        trailing: stop,
      ),
    };
  }
}

/// The catalog, the models added by link, and everything else downloaded.
class _TextModels extends ConsumerWidget {
  const _TextModels();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final installed = ref.watch(installedLocalModelsProvider);
    final added = ref.watch(addedLocalModelsProvider);
    final engine = ref.watch(localEngineProvider);
    final loaded = ref.watch(localLlmStateProvider);
    final store = engine.store;
    // A catalog entry too heavy for this device is not offered, unless it is
    // downloaded already, which keeps its row and runs as before.
    final offered = [
      for (final model in engine.catalog)
        if (engine.offers(model) || installed.contains(model.id)) model,
      ...added,
    ];
    final listed = {for (final model in offered) model.id};
    // A model added by link in an earlier session, or one an older catalog
    // offered: kept, and run, until it is deleted.
    final others = [
      for (final model in store.downloadedSync())
        if (!listed.contains(model.id))
          OnDiskModel(id: model.id, name: model.name, source: model.url),
    ];
    final allowed = engine.budget.bytes;
    final smallest = engine.catalog.map(ModelBudget.footprintOf).minOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(
          context.tr(ModelsPhrase.textModels),
          description: context.tr(ModelsPhrase.runLanguageModelsOfflineOn),
        ),
        // The allowance is the launch's reading, while the readings above are
        // live; the subtitle says so rather than leaving the two to disagree.
        if (allowed != null &&
            smallest != null &&
            offered.isEmpty &&
            others.isEmpty)
          ListTile(
            title: Text(context.tr(ModelsPhrase.noModelsFitThisDevices)),
            subtitle: Text(
              context.tr(ModelsPhrase.theSmallestNeedsSmallestThis, {
                "smallest": formatSize(smallest),
                "allowed": formatSize(allowed),
              }),
            ),
          ),
        for (final model in offered)
          ModelDownloadTile(
            model: InstallableLocalModel(model, store),
            installed: installed.contains(model.id),
            deleteMessage: (m) =>
                textModelDeleteMessage(m, loaded, context.tr, again: true),
          ),
        for (final model in others)
          ModelDownloadTile(
            model: InstallableLocalModel(model, store),
            installed: true,
            deleteMessage: (m) =>
                textModelDeleteMessage(m, loaded, context.tr, again: false),
          ),
        if (engine.fromLink != null)
          AdvancedRow(
            title: context.tr(ModelsPhrase.addModel),
            values: const [AdvancedAction()],
            at: const AppAddress(),
            child: AddButtonRow(
              child: OutlinedButton.icon(
                icon: const Icon(Icons.add_link),
                label: Text(context.tr(ModelsPhrase.addModel)),
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const AddLocalModelPage()),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// One voice kind's catalog, every entry listed whether it is installed or
/// not. Recognition and synthesis apart, since a single list would leave the
/// reader working out which ones speak.
class _VoiceModels extends ConsumerWidget {
  const _VoiceModels.recognition()
    : title = ModelsPhrase.speechRecognition,
      description = ModelsPhrase.transcribeSpeechInVoiceMode,
      models = recognitionModels;

  const _VoiceModels.speech()
    : title = ModelsPhrase.speechSynthesis,
      description = ModelsPhrase.readRepliesAloudInVoice,
      models = speechModels;

  final Phrase title;
  final Phrase description;
  final List<VoiceModel> models;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final installed = ref.watch(installedVoiceModelsProvider);
    final store = ref.read(voiceModelStoreProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(context.tr(title), description: context.tr(description)),
        for (final model in models)
          ModelDownloadTile(
            model: InstallableVoiceModel(model, store),
            installed: installed.contains(model.id),
            deleteMessage: (m) => context.tr(
              ModelsPhrase.sizeToDownloadAgainIf,
              {"size": formatSize(m.bytes)},
            ),
          ),
      ],
    );
  }
}

/// A model as a row: what it is, what it costs, and the one button that
/// applies to it: download, cancel, or delete.
class ModelDownloadTile extends ConsumerWidget {
  const ModelDownloadTile({
    super.key,
    required this.model,
    required this.installed,
    required this.deleteMessage,
  });

  final Installable model;
  final bool installed;
  final String Function(Installable model) deleteMessage;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Its own row only: a progress event names one model, and watching the
    // whole state would rebuild every row for it.
    final progress = ref.watch(
      modelDownloadsProvider.select((s) => s.active[model.id]),
    );
    final failure = ref.watch(
      modelDownloadsProvider.select((s) => s.failures[model.id]),
    );
    final downloads = ref.read(modelDownloadsProvider.notifier);
    final tone = Theme.of(context).colorScheme.primary;
    return CatalogTile(
      title: Row(
        children: [
          Flexible(child: Text(model.name)),
          if (model.multilingual) ...[
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: tone),
              ),
              child: Text(
                context.tr(ModelsPhrase.multilingual),
                style: Theme.of(
                  context,
                ).textTheme.labelSmall?.copyWith(color: tone),
              ),
            ),
          ],
        ],
      ),
      tags: modelTags(model.facts, context.tr),
      note: context.tr.maybe(model.note),
      failure: failure,
      progress: progress,
      trailing: CatalogAction(
        downloading: progress != null,
        installed: installed,
        onCancel: () => downloads.cancel(model.id),
        onDelete: () => guarded(context, () => downloads.delete(model)),
        onDownload: () => downloads.install(model),
        deleteTitle: context.tr(SettingsPhrase.deleteName, {
          "name": model.name,
        }),
        deleteMessage: deleteMessage(model),
      ),
    );
  }
}

/// How on-device text models run: how many may be loaded at once, what they
/// run on, and how much context they are given.
///
/// There is no model picker here: every model on disk is offered by the
/// on-device provider, so which one a turn uses is chosen where every other
/// model is, and asking for one is what loads it.
///
/// Each setting is drawn only where the engine reads it: a [LocalControl] it
/// names, a device list or core count it answers, a prefill it has.
class LocalLlmSettingsPage extends ConsumerWidget {
  const LocalLlmSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controls = ref.watch(localEngineProvider).controls;
    final prefill = ref.watch(localPrefillProvider) != null;
    final notifier = ref.read(appSettingsProvider.notifier);
    return Scaffold(
      appBar: PageBar(title: context.tr(ModelsPhrase.llmSettings)),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          // About the device rather than the model: each is its own process
          // holding its own weights and KV cache.
          if (controls.contains(LocalControl.maxRunning))
            ScopedChoice(
              setting: SettingKeys.maxLocalModels,
              at: const AppAddress(),
              title: context.tr(ModelsPhrase.maxLLMsRunning),
              options: {
                1: context.tr(ModelsPhrase.oneAtATime),
                2: context.tr(ModelsPhrase.twoASmallModelNaming),
              },
              write: notifier.setMaxLocalModels,
            ),
          const _DevicePicker(),
          // The setting here that is really about memory. Unset is per
          // model: what a token of its KV cache costs divided into the budget.
          if (controls.contains(LocalControl.context))
            ScopedChoice(
              setting: SettingKeys.localModelContext,
              at: const AppAddress(),
              title: context.tr(ModelsPhrase.context),
              unsetLabel: context.tr(ModelsPhrase.perModel),
              options: {
                for (final size in const [2048, 4096, 8192, 16384, 32768])
                  size: context.tr(ModelsPhrase.nTokens, {"n": size}),
              },
              write: notifier.setLocalContext,
            ),
          const _ThreadsSlider(),
          if (prefill)
            ScopedSwitch(
              setting: SettingKeys.localModelPrefill,
              at: const AppAddress(),
              title: context.tr(ModelsPhrase.prefillThePrompt),
              subtitle: context.tr(ModelsPhrase.warmTheDefaultModelsSystem),
              write: notifier.setLocalPrefill,
            ),
          // One dump is one request to the model, so a turn that runs five
          // commands writes five.
          if (controls.contains(LocalControl.kvCache))
            ScopedChoice(
              setting: SettingKeys.localModelKvCachePrompts,
              at: const AppAddress(),
              title: context.tr(ModelsPhrase.cachedPrompts),
              description: context.tr(ModelsPhrase.keptAcrossEveryChatAnd),
              unsetMeans: AppSettings.defaultKvCachePrompts,
              options: {
                0: context.tr(CommonPhrase.off),
                for (final n in const [5, 20, 30, 50])
                  n: context.tr(ModelsPhrase.nPrompts, {"n": n}),
              },
              write: notifier.setLocalKvCachePrompts,
            ),
        ],
      ),
    );
  }
}

/// What runs the arithmetic. Everything but the CPU is discovered, so on
/// most devices this is one entry and says so. Not drawn where the engine
/// offers no choice.
class _DevicePicker extends ConsumerWidget {
  const _DevicePicker();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final found = ref.watch(localDevicesProvider);
    final picked = ref.watch(
      appSettingsProvider.select((s) => s.localModelDevice),
    );
    // Enumerating spawns the server, so for a second there is no answer yet,
    // and "no accelerator" is a thing to say once rather than take back.
    if (found.isLoading) {
      return LabelledField(
        label: context.tr(ModelsPhrase.runsOn),
        child: Text(context.tr(ModelsPhrase.looking)),
      );
    }
    if (found.hasValue && found.value == null) return const SizedBox.shrink();
    final devices = found.asData?.value ?? const [];
    if (devices.isEmpty) {
      return LabelledField(
        label: context.tr(ModelsPhrase.runsOn),
        child: Text(context.tr(ModelsPhrase.theCpuThisBuildFound)),
      );
    }
    return InstalledPicker(
      label: context.tr(ModelsPhrase.runsOn),
      // Null is auto, the best accelerator found: the CPU is a choice below
      // the accelerators, the slow option on a device that has one.
      none: context.tr(ModelPhrase.auto),
      options: {
        for (final device in devices)
          device.name: [
            device.compute.label,
            device.description,
            if (device.totalBytes != null) formatSize(device.totalBytes!),
          ].join(" · "),
        LocalDevice.cpu: "CPU",
      },
      value: picked,
      onPick: (device) => guarded(
        context,
        () => ref.read(appSettingsProvider.notifier).setLocalDevice(device),
      ),
    );
  }
}

/// How many cores the server runs on: every big core by default, fewer
/// trading speed for battery. Drawn only where the machine answered with
/// more than one.
class _ThreadsSlider extends ConsumerStatefulWidget {
  const _ThreadsSlider();

  @override
  ConsumerState<_ThreadsSlider> createState() => _ThreadsSliderState();
}

class _ThreadsSliderState extends ConsumerState<_ThreadsSlider> {
  /// The thumb while it is dragged: the setting is written once the finger
  /// lifts, since each write restarts the server on the next turn.
  double? _dragging;

  /// The top of the range is the default, stored as unset so it tracks the
  /// machine's count.
  void _set(int? threads, int max) => guarded(
    context,
    () => ref
        .read(appSettingsProvider.notifier)
        .setLocalThreads(threads == null || threads >= max ? null : threads),
  );

  @override
  Widget build(BuildContext context) {
    final max = ref.watch(localEngineProvider).maxThreads;
    if (max == null || max <= 1) return const SizedBox.shrink();
    final chosen = ref.watch(
      appSettingsProvider.select((s) => s.localModelThreads),
    );
    final value = _dragging ?? (chosen ?? max).toDouble();
    return LabelledField(
      label: context.tr(ModelsPhrase.cpuCores),
      child: ResettableField(
        reset: chosen == null
            ? null
            : Reset(
                title: context.tr(ModelsPhrase.cpuCores),
                to: TheDefault(context.tr(ModelsPhrase.allN, {"n": max})),
                restore: () => _set(null, max),
                undo: () => _set(chosen, max),
              ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Slider(
              value: value.clamp(1, max.toDouble()),
              min: 1,
              max: max.toDouble(),
              divisions: max - 1,
              label: "${value.round()}",
              onChanged: (v) => setState(() => _dragging = v),
              onChangeEnd: (v) {
                setState(() => _dragging = null);
                _set(v.round(), max);
              },
            ),
            mutedParagraph(
              context,
              chosen == null
                  ? context.tr(ModelsPhrase.allNCoresFewerIs, {"n": max})
                  : context.tr(ModelsPhrase.chosenOfNCores, {
                      "chosen": chosen,
                      "n": max,
                    }),
            ),
          ],
        ),
      ),
    );
  }
}

/// A model from any link to a GGUF. Only the link is needed: what the server
/// needs is read off the file once it has arrived, and the rest is what the
/// row will say about it.
class AddLocalModelPage extends ConsumerStatefulWidget {
  const AddLocalModelPage({super.key});

  @override
  ConsumerState<AddLocalModelPage> createState() => _AddLocalModelPageState();
}

class _AddLocalModelPageState extends ConsumerState<AddLocalModelPage> {
  final _url = TextEditingController();
  final _name = TextEditingController();
  final _parameters = TextEditingController();
  final _licence = TextEditingController();
  final _sha256 = TextEditingController();

  @override
  void dispose() {
    for (final field in [_url, _name, _parameters, _licence, _sha256]) {
      field.dispose();
    }
    super.dispose();
  }

  bool get _ready =>
      _url.text.trim().isNotEmpty &&
      modelLinkProblem(_url.text) == null &&
      modelHashProblem(_sha256.text) == null;

  void _add() {
    addLocalModelByLink(
      ref.read,
      url: _url.text,
      name: _name.text,
      parameters: _parameters.text,
      licence: _licence.text,
      sha256: _sha256.text,
    );
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    TextField field(
      TextEditingController controller,
      String label, {
      String? helper,
      String? error,
      bool autofocus = false,
    }) => TextField(
      controller: controller,
      autofocus: autofocus,
      onChanged: (_) => setState(() {}),
      decoration: InputDecoration(
        labelText: label,
        helperText: helper,
        helperMaxLines: 2,
        errorText: error,
      ),
    );
    return Scaffold(
      appBar: PageBar(title: context.tr(ModelsPhrase.addModel)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          field(
            _url,
            context.tr(ModelsPhrase.link),
            helper: context.tr(ModelsPhrase.toAGgufFileE),
            error: context.tr.maybe(modelLinkProblem(_url.text)),
            autofocus: true,
          ),
          const SizedBox(height: 16),
          field(
            _name,
            context.tr(CommonPhrase.nameLabel),
            helper: context.tr(ModelsPhrase.emptyTakesTheOneInside),
          ),
          const SizedBox(height: 16),
          field(
            _parameters,
            context.tr(ModelsPhrase.parameters),
            helper: context.tr(ModelsPhrase.asThePublisherWritesIt),
          ),
          const SizedBox(height: 16),
          field(_licence, context.tr(ModelsPhrase.licence)),
          const SizedBox(height: 16),
          field(
            _sha256,
            "SHA-256",
            helper: context.tr(ModelsPhrase.checkedBeforeTheFileIs),
            error: context.tr.maybe(modelHashProblem(_sha256.text)),
          ),
          const SizedBox(height: 24),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton(
              onPressed: _ready
                  ? () => guarded(context, () async => _add())
                  : null,
              child: Text(context.tr(CommonPhrase.download)),
            ),
          ),
        ],
      ),
    );
  }
}
