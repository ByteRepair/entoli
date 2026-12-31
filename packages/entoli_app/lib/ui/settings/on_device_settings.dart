import "package:collection/collection.dart";
import "package:entoli_core/model/l10n/translation.dart";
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
import "package:entoli_core/transcript/reader.dart" show SettingReader;
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/busy.dart";
import "package:entoli_core/view/widgets/page_bar.dart";
import "package:entoli_core/view/widgets/unfold.dart";

import "../../app/downloads/model_downloads.dart";
import "../../app/l10n/language.dart" show deviceLanguagesProvider;
import "../../app/settings/advanced.dart";
import "../../app/settings/on_device.dart";
import "../../app/settings/scope.dart" show AppAddress;
import "../../core/l10n/translation.dart";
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
import "settings_category.dart";
import "settings_part_page.dart";

class OnDeviceSettings extends SettingsCategoryPage {
  const OnDeviceSettings({super.key});

  @override
  SettingsCategory get category => SettingsCategory.onDevice;

  @override
  List<SettingsSection> get sections => const [
    SettingsSection("onDevice.models", OnDeviceSection()),
  ];

  @override
  bool supported(SettingReader reader) =>
      reader.watch(localEngineProvider).available ||
      reader.watch(voiceProvider).hasModelCatalog;
}

/// A kind nothing here can run is left off: text models where the build has
/// no server, voice models where the platform has no sherpa.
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
            title: context.tr.models.llmSettings,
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
                  title: context.tr.models.llmSettings,
                  subtitle: context.tr.models.hardwareContextAndCaching,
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
            context.tr.models.textModels,
            description: context.tr.models.thisBuildCarriesNoModel,
          ),
        if (voices) ...[
          const Divider(),
          _VoiceModels.recognition(),
          const Divider(),
          _VoiceModels.speech(),
        ],
      ],
    );
  }
}

/// What is loaded right now: loading takes the better part of a minute,
/// nothing here started it, and a model that will not fit says so only here.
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
          context.tr.models.runningModels,
          description: total == null
              ? null
              : context.tr.models.sizeInMemory(size: formatSize(total)),
        ),
        if (usage != null) _MemoryBar(usage),
        const _Prefilling(),
        if (running.isEmpty)
          ListTile(
            title: Text(context.tr.models.nothingLoaded),
            subtitle: Text(context.tr.models.theFirstChatToAsk),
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
                child: Text(context.tr.models.unloadAll),
              ),
            ),
            subtitle: Text(context.tr.models.freesWhatEveryLoadedModel),
          ),
        ],
      ],
    );
  }
}

/// The device's memory as one bar, loaded or not, with the readings it was
/// measured from.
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
                context.tr.models.modelLimitSize(size: formatSize(limit)),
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
              context.tr.models.sharedRuntime,
              formatSize(shared),
              shared / whole,
              c.outline,
            ),
        ],
        readings: [
          for (final r in device.readings)
            MeterReading(r.label.said(context.tr), formatSize(r.bytes)),
        ],
      ),
    );
  }
}

/// The warm-up in progress, its own row because a model can be warming
/// before any chat has loaded one.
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
      title: Text(context.tr.models.prefillingName(name: state.name)),
      subtitle: Text(context.tr.models.warmingItsSystemPromptSo(pct: pct)),
    );
  }
}

class _RunningRow extends ConsumerWidget {
  const _RunningRow(this.state, this.usage, {super.key});

  final LocalLlmState state;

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
      tooltip: context.tr.models.unloadName(name: name),
      onPressed: () => guarded(context, () => engine.stop(state.modelId)),
    );
    return switch (state.phase) {
      LocalLlmPhase.starting => ListTile(
        leading: const SizedBox.square(
          dimension: 20,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
        title: Text(context.tr.models.loadingName(name: name)),
        subtitle: Text(context.tr.models.aChatSentBeforeThis),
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
              context.tr.models.nTokensOfContext(n: tokenCount(length)),
            if (usage != null)
              context.tr.models.sizeInMemory(size: formatSize(usage.bytes)),
            if (usage?.tokens case final tokens? when tokens > 0)
              context.tr.models.nTokensCached(n: tokenCount(tokens)),
          ].join(" · "),
        ),
        trailing: stop,
      ),
      LocalLlmPhase.failed => ListTile(
        isThreeLine: true,
        leading: Icon(Icons.error_outline, color: theme.colorScheme.error),
        title: Text(context.tr.models.nameWouldNotLoad(name: name)),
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
          context.tr.models.textModels,
          description: context.tr.models.runLanguageModelsOfflineOn,
        ),
        // The allowance is the launch's reading, while the readings above are
        // live; the subtitle says so rather than leaving the two to disagree.
        if (allowed != null &&
            smallest != null &&
            offered.isEmpty &&
            others.isEmpty)
          ListTile(
            title: Text(context.tr.models.noModelsFitThisDevices),
            subtitle: Text(
              context.tr.models.theSmallestNeedsSmallestThis(
                allowed: formatSize(allowed),
                smallest: formatSize(smallest),
              ),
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
            title: context.tr.models.addModel,
            values: const [AdvancedAction("onDevice.addModel")],
            at: const AppAddress(),
            child: AddButtonRow(
              child: OutlinedButton.icon(
                icon: const Icon(Icons.add_link),
                label: Text(context.tr.models.addModel),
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

/// One voice kind's catalog, installed or not; recognition and synthesis are
/// apart so the reader knows which ones speak.
class _VoiceModels extends ConsumerWidget {
  _VoiceModels.recognition()
    : title = Phrase((tr) => tr.models.speechRecognition),
      description = Phrase((tr) => tr.models.transcribeSpeechInVoiceMode),
      offered = recognitionModels,
      isKind = ((m) => m is RecognitionModel);

  _VoiceModels.speech()
    : title = Phrase((tr) => tr.models.speechSynthesis),
      description = Phrase((tr) => tr.models.readRepliesAloudInVoice),
      offered = speechModels,
      isKind = ((m) => m is SpeechModel);

  final Phrase title;
  final Phrase description;
  final List<VoiceModel> offered;
  final bool Function(VoiceModel) isKind;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final installed = ref.watch(installedVoiceModelsProvider);
    // A row this build cannot run is drawn only to be deleted.
    final runs = ref.watch(voiceModelRunsProvider);
    final store = ref.read(voiceModelStoreProvider);
    final ids = {for (final m in offered) m.id};
    // Installed ones the catalog dropped are drawn so their space can be freed.
    // TinyASR's packs are not dropped models: they live inside its group.
    final dropped = store.downloadedSync().where(
      (m) => isKind(m) && m is! TinyAsrPack && !ids.contains(m.id),
    );
    Widget tile(VoiceModel model, {Phrase? note}) => ModelDownloadTile(
      model: InstallableVoiceModel(model, store, note: note),
      installed: installed.contains(model.id),
      deleteMessage: (m) =>
          context.tr.models.sizeToDownloadAgainIf(size: formatSize(m.bytes)),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(
          title.said(context.tr),
          description: description.said(context.tr),
        ),
        for (final m in offered)
          if (m is TinyAsrModel)
            _TinyAsrGroup(model: m)
          else if (runs(m) || installed.contains(m.id))
            tile(m),
        for (final m in dropped)
          tile(m, note: Phrase((tr) => tr.catalog.noLongerOffered)),
      ],
    );
  }
}

/// Every TinyASR pack code the catalog lists.
final _tinyAsrPackIds = {for (final pack in tinyAsrPacks) pack.id};

/// TinyASR's packs as one row: what every pack shares on the heading, and a
/// language pack per child row once expanded.
class _TinyAsrGroup extends ConsumerStatefulWidget {
  const _TinyAsrGroup({required this.model});

  final TinyAsrModel model;

  @override
  ConsumerState<_TinyAsrGroup> createState() => _TinyAsrGroupState();
}

class _TinyAsrGroupState extends ConsumerState<_TinyAsrGroup> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final tr = context.tr;
    final installed = ref.watch(installedVoiceModelsProvider);
    final runs = ref.watch(voiceModelRunsProvider);
    final store = ref.read(voiceModelStoreProvider);
    // A pack this build cannot run is drawn only to be deleted; with neither
    // an engine nor an installed pack the whole group is hidden. Installed
    // packs the catalog dropped are rows here too, so they can be deleted.
    final shown = tinyAsrPacksInOrder([
      for (final pack in tinyAsrPacks)
        if (runs(pack) || installed.contains(pack.id)) pack,
      for (final pack in store.downloadedSync().whereType<TinyAsrPack>())
        if (!_tinyAsrPackIds.contains(pack.id)) pack,
    ]);
    if (shown.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        CatalogTile(
          title: Text(widget.model.name),
          tags: modelTags((
            parameters: null,
            languages: widget.model.languages,
            bytes: null,
            quantisation: null,
            context: null,
            voices: null,
            licence: widget.model.licence,
          ), tr),
          note: widget.model.note?.said(tr),
          trailing: IconButton(
            icon: UnfoldTurn(
              open: _expanded,
              turns: 0.5,
              child: const Icon(Icons.expand_more),
            ),
            tooltip: _expanded
                ? tr.models.hideLanguages
                : tr.models.showLanguages,
            onPressed: () => setState(() => _expanded = !_expanded),
          ),
        ),
        Unfold(
          open: _expanded,
          builder: (context) {
            final labels = {
              for (final pack in shown)
                pack.id: pack.languages.said(context.tr),
            };
            final packs = _ordered(shown, installed, labels);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final pack in packs)
                  Padding(
                    key: ValueKey(pack.id),
                    padding: const EdgeInsets.only(left: 16),
                    child: ModelDownloadTile(
                      model: InstallableVoiceModel(
                        pack,
                        store,
                        note: _tinyAsrPackIds.contains(pack.id)
                            ? null
                            : Phrase((tr) => tr.catalog.noLongerOffered),
                      ),
                      installed: installed.contains(pack.id),
                      title: labels[pack.id],
                      summary: "${pack.pack} · ${formatSize(pack.bytes)}",
                      showFacts: false,
                      deleteMessage: (m) => context.tr.models
                          .sizeToDownloadAgainIf(size: formatSize(m.bytes)),
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }

  /// The device's language pack first, then installed ones, then by the
  /// language name shown.
  List<TinyAsrPack> _ordered(
    List<TinyAsrPack> shown,
    Set<String> installed,
    Map<String, String> labels,
  ) {
    final device = tinyAsrPackFor(
      ref.watch(deviceLanguagesProvider).firstOrNull,
      shown,
    );
    String key(TinyAsrPack pack) => labels[pack.id]!.toLowerCase();
    final rest =
        [
          for (final pack in shown)
            if (pack != device) pack,
        ]..sort((a, b) {
          final ai = installed.contains(a.id) ? 0 : 1;
          final bi = installed.contains(b.id) ? 0 : 1;
          return ai != bi ? ai.compareTo(bi) : key(a).compareTo(key(b));
        });
    return [?device, ...rest];
  }
}

class ModelDownloadTile extends ConsumerWidget {
  const ModelDownloadTile({
    super.key,
    required this.model,
    required this.installed,
    required this.deleteMessage,
    this.title,
    this.summary,
    this.showFacts = true,
  });

  final Installable model;
  final bool installed;
  final String Function(Installable model) deleteMessage;

  /// What the row is called, over the installable's name.
  final String? title;

  /// The line under the title, where the row has one.
  final String? summary;

  /// Whether the row carries the model's facts and multilingual badge; false
  /// for a TinyASR pack, whose heading and parent say those.
  final bool showFacts;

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
    final title = this.title ?? model.name;
    return CatalogTile(
      title: Row(
        children: [
          Flexible(child: Text(title)),
          if (showFacts && model.multilingual) ...[
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: tone),
              ),
              child: Text(
                context.tr.models.multilingual,
                style: Theme.of(
                  context,
                ).textTheme.labelSmall?.copyWith(color: tone),
              ),
            ),
          ],
        ],
      ),
      summary: summary,
      tags: showFacts ? modelTags(model.facts, context.tr) : const [],
      note: model.note?.said(context.tr),
      failure: failure,
      progress: progress,
      trailing: CatalogAction(
        downloading: progress != null,
        installed: installed,
        onCancel: () => downloads.cancel(model.id),
        onDelete: () => guarded(context, () => downloads.delete(model)),
        onDownload: () => downloads.install(model),
        deleteTitle: context.tr.settings.deleteName(name: title),
        deleteMessage: deleteMessage(model),
      ),
    );
  }
}

/// There is no model picker here: every model on disk is offered by the
/// on-device provider, and asking for one is what loads it.
class LocalLlmSettingsPage extends ConsumerWidget {
  const LocalLlmSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tr = context.tr;
    final controls = ref.watch(localEngineProvider).controls;
    final prefill = ref.watch(localPrefillProvider) != null;
    final notifier = ref.read(appSettingsProvider.notifier);
    return Scaffold(
      appBar: PageBar(title: tr.models.llmSettings),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          // About the device rather than the model: each is its own process
          // holding its own weights and KV cache.
          if (controls.contains(LocalControl.maxRunning))
            ScopedChoice(
              setting: SettingKeys.maxLocalModels,
              at: const AppAddress(),
              title: tr.models.maxLLMsRunning,
              options: {
                1: tr.models.oneAtATime,
                2: tr.models.twoASmallModelNaming,
              },
              write: notifier.setMaxLocalModels,
            ),
          const _DevicePicker(),
          // Unset is per model: what a token of its KV cache costs divided
          // into the budget.
          if (controls.contains(LocalControl.context))
            ScopedChoice(
              setting: SettingKeys.localModelContext,
              at: const AppAddress(),
              title: tr.models.context,
              unsetLabel: tr.models.perModel,
              options: {
                for (final size in const [2048, 4096, 8192, 16384, 32768])
                  size: tr.models.nTokens(n: size),
              },
              write: notifier.setLocalContext,
            ),
          const _ThreadsSlider(),
          if (prefill)
            ScopedSwitch(
              setting: SettingKeys.localModelPrefill,
              at: const AppAddress(),
              title: tr.models.prefillThePrompt,
              subtitle: tr.models.warmTheDefaultModelsSystem,
              write: notifier.setLocalPrefill,
            ),
          // One dump is one request to the model, so a turn that runs five
          // commands writes five.
          if (controls.contains(LocalControl.kvCache))
            ScopedChoice(
              setting: SettingKeys.localModelKvCachePrompts,
              at: const AppAddress(),
              title: tr.models.cachedPrompts,
              description: tr.models.keptAcrossEveryChatAnd,
              unsetMeans: AppSettings.defaultKvCachePrompts,
              options: {
                0: tr.common.off,
                for (final n in const [5, 20, 30, 50])
                  n: tr.models.nPrompts(n: n),
              },
              write: notifier.setLocalKvCachePrompts,
            ),
        ],
      ),
    );
  }
}

/// What runs the arithmetic; everything but the CPU is discovered, so on
/// most devices this is one entry.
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
        label: context.tr.models.runsOn,
        child: Text(context.tr.models.looking),
      );
    }
    if (found.hasValue && found.value == null) return const SizedBox.shrink();
    final devices = found.asData?.value ?? const [];
    if (devices.isEmpty) {
      return LabelledField(
        label: context.tr.models.runsOn,
        child: Text(context.tr.models.theCpuThisBuildFound),
      );
    }
    return InstalledPicker(
      label: context.tr.models.runsOn,
      // Null is auto, the best accelerator found: the CPU is a choice below
      // the accelerators, the slow option on a device that has one.
      none: context.tr.model.auto,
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

/// How many cores the server runs on, every big core by default, fewer
/// trading speed for battery.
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
      label: context.tr.models.cpuCores,
      child: ResettableField(
        reset: chosen == null
            ? null
            : Reset(
                title: context.tr.models.cpuCores,
                to: TheDefault(context.tr.models.allN(n: max)),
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
                  ? context.tr.models.allNCoresFewerIs(n: max)
                  : context.tr.models.chosenOfNCores(chosen: chosen, n: max),
            ),
          ],
        ),
      ),
    );
  }
}

/// A model from any link to a GGUF; what the server needs is read off the
/// file once it arrives.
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
    final tr = context.tr;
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
      appBar: PageBar(title: tr.models.addModel),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          field(
            _url,
            tr.models.link,
            helper: tr.models.toAGgufFileE,
            error: modelLinkProblem(_url.text)?.said(tr),
            autofocus: true,
          ),
          const SizedBox(height: 16),
          field(
            _name,
            tr.common.nameLabel,
            helper: tr.models.emptyTakesTheOneInside,
          ),
          const SizedBox(height: 16),
          field(
            _parameters,
            tr.models.parameters,
            helper: tr.models.asThePublisherWritesIt,
          ),
          const SizedBox(height: 16),
          field(_licence, tr.models.licence),
          const SizedBox(height: 16),
          field(
            _sha256,
            "SHA-256",
            helper: tr.models.checkedBeforeTheFileIs,
            error: modelHashProblem(_sha256.text)?.said(tr),
          ),
          const SizedBox(height: 24),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton(
              onPressed: _ready
                  ? () => guarded(context, () async => _add())
                  : null,
              child: Text(tr.common.download),
            ),
          ),
        ],
      ),
    );
  }
}
