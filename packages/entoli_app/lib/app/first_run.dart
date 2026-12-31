import "dart:async";

import "package:entoli_core/model/l10n/translation.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_riverpod/misc.dart" show ProviderListenable;
import "package:uuid/uuid.dart";
import "package:entoli_core/model/formatting.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/agent_browser.dart" show embeddedBrowserId;
import "package:entoli_core/model/chat_log.dart";
import "package:entoli_core/model/download.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/project.dart";
import "package:entoli_core/model/rootfs.dart";
import "package:entoli_core/transcript/translation.dart";

import "../core/l10n/translation.dart";
import "../providers.dart";
import "selection.dart";
import "downloads/browser_downloads.dart";
import "downloads/downloads.dart" show DownloadState;
import "downloads/rootfs_downloads.dart";

/// How many models a chat can be answered by: one whose window is too small
/// for turns, which an Apple device lists before anything is set up, does not
/// open the tour's gate.
final agentModelCountProvider = Provider<int>((ref) {
  final device = ref.watch(deviceModelsProvider);
  final models = ref.watch(availableModelsProvider).value ?? const [];
  return models
      .where(
        (m) => device.provider(m.providerId)?.holdsTurns(m.modelId) ?? true,
      )
      .length;
});

/// Whether some model is reachable and new chats have one to answer them:
/// what the model page waits on.
final modelReadyProvider = Provider<bool>((ref) {
  final reachable = ref.watch(agentModelCountProvider) > 0;
  final chosen = ref.watch(
    resolvedSettingsProvider.select((s) => s.defaultProviderId != null),
  );
  return reachable && chosen;
});

/// What a platform's first launch sets up ahead of the welcome tour: its
/// steps, in order, and how the bar counts them.
class SetupPlan {
  const SetupPlan(
    this.steps, {
    this.progress = const StepProgress(),
    this.firstRun = true,
  });

  final List<SetupStep> steps;
  final SetupProgress progress;

  /// Whether this is the first launch's, rather than a later one's
  /// putting back what has gone.
  final bool firstRun;
}

/// The plan this device runs: the steps of each of the app's
/// [setupSourcesProvider], in order.
///
/// Once the tour is finished only the steps that [SetupStep.repeats] are
/// left, so a launch whose catalog has gone fetches it again, and one whose
/// picked Linux this device no longer runs installs the one it does.
final setupPlanProvider = Provider<SetupPlan>((ref) {
  final firstRun = !ref.watch(
    appSettingsProvider.select((s) => s.licenceAccepted),
  );
  final steps = [
    for (final source in ref.watch(setupSourcesProvider))
      ...source.stepsFor(ref),
  ];
  return SetupPlan(
    [
      for (final step in steps)
        if (firstRun || step.repeats) step,
    ],
    progress: ref.watch(linuxHostProvider).runsLinux
        ? const StepProgress()
        : const PlanProgress(),
    firstRun: firstRun,
  );
});

/// Something a launch may have to set up before the app is used: the steps it
/// adds to this device's plan.
abstract class SetupSource {
  const SetupSource();

  /// Its steps on this device, none where it needs nothing. Read through
  /// [ref], so the plan is built again when what they depend on changes.
  Iterable<SetupStep> stepsFor(Ref ref);
}

/// The sources an app sets up from when it names none of its own. A CLI
/// program is none of them: it is installed when the provider that runs it is
/// connected, by the sign-in that connecting starts.
const builtInSetupSources = <SetupSource>[
  ModelCatalogSource(),
  LinuxSource(),
  AgentBrowserSource(),
];

/// The sources the plan is built from, in order. Overridden with the app's
/// own list.
final setupSourcesProvider = Provider<List<SetupSource>>(
  (ref) => builtInSetupSources,
);

/// models.dev's catalog, which every device fetches first.
class ModelCatalogSource extends SetupSource {
  const ModelCatalogSource();

  @override
  Iterable<SetupStep> stepsFor(Ref ref) => const [ModelCatalogSetup()];
}

/// Alpine, where this device runs a Linux (proot on Android, the emulator on
/// iOS): where a phone's commands run.
class LinuxSource extends SetupSource {
  const LinuxSource();

  @override
  Iterable<SetupStep> stepsFor(Ref ref) {
    final linux = ref.watch(linuxHostProvider);
    if (!linux.runsLinux) return const [];
    final replace = ref.watch(
      appSettingsProvider.select(
        (s) => s.rootfsId != null && linux.offered(s.rootfsId) == null,
      ),
    );
    return [AlpineSetup(linux, repeats: replace)];
  }
}

/// Helium, where the agent drives a browser the app launches rather than its
/// own WebView: the desktops.
class AgentBrowserSource extends SetupSource {
  const AgentBrowserSource();

  @override
  Iterable<SetupStep> stepsFor(Ref ref) {
    final browser = ref.watch(agentBrowserProvider);
    return browser.available && !browser.inApp
        ? const [HeliumSetup()]
        : const [];
  }
}

/// One thing a [SetupPlan] installs and makes the setting it is for. Picking
/// it is what makes it [done], so the page has no Next.
abstract class SetupStep {
  const SetupStep();

  /// What is installed, as the page names it.
  Phrase get name;

  /// The line under the page's title, until a failure replaces it.
  Phrase get subtitle;

  /// What becomes of it when skipped, after "Skipped, ". Null where the app
  /// does not go on without it: a failure then offers Retry alone, and the
  /// setup is not left until it is done. To hold on later launches too, such
  /// a step [repeats].
  Phrase? get whenSkipped;

  bool get skippable => whenSkipped != null;

  /// Whether it runs again on a later launch where it is not [done], rather
  /// than on the first alone.
  bool get repeats => false;

  /// Whether [progressOf] counts anything, for a bar to fill from.
  bool get counts => true;

  /// Whether its setting is picked.
  ProviderListenable<bool> get done;

  /// What changes as it runs, for the page to read [progressOf] and
  /// [failureOf] again.
  ProviderListenable<Object?> get changes;

  /// Where its download is, or null where nothing counts.
  DownloadProgress? progressOf(Ref ref);

  Phrase? failureOf(Ref ref);

  /// Picks it where it is already on disk, otherwise starts the download.
  void start(Ref ref);

  /// Picks it once its download lands, where the catalog does not already:
  /// heard for as long as [ref] lives.
  void listen(Ref ref) {}

  /// The line under the bar, given where its download is.
  String status(DownloadProgress? progress, Translations tr) {
    final named = name.said(tr);
    return switch (progress) {
      null => tr.devices.starting,
      DownloadProgress(unpacking: true) => tr.devices.unpackingName(
        name: named,
      ),
      DownloadProgress(total: > 0) => tr.devices.downloadingNameReceivedOfTotal(
        name: named,
        received: formatSize(progress.received),
        total: formatSize(progress.total),
      ),
      _ => tr.devices.downloadingName(name: named),
    };
  }
}

/// How the setup screen's bar reads.
abstract class SetupProgress {
  const SetupProgress();

  /// The bar from 0 to 1, or null to leave it indeterminate: [done] of
  /// [count] steps are behind [step], whose download is at [progress].
  double? fraction(
    SetupStep step,
    int done,
    int count,
    DownloadProgress? progress,
  );
}

/// The bar is the current step's download alone, filling again for each step
/// and indeterminate while there is nothing to count — before the first byte
/// and while it unpacks.
class StepProgress extends SetupProgress {
  const StepProgress();

  @override
  double? fraction(
    SetupStep step,
    int done,
    int count,
    DownloadProgress? progress,
  ) => progress?.bar;
}

/// One bar for the whole plan, each step an equal share of it and unpacking
/// [unpackShare] of that, so it only ever moves forward.
class PlanProgress extends SetupProgress {
  const PlanProgress({this.unpackShare = 0.2});

  final double unpackShare;

  /// Indeterminate for a step that counts nothing, which would otherwise
  /// hold the bar still for the whole of it.
  @override
  double? fraction(
    SetupStep step,
    int done,
    int count,
    DownloadProgress? progress,
  ) {
    if (!step.counts) return null;
    final fetched = 1 - unpackShare;
    final within = switch (progress) {
      null => 0.0,
      // Unpacking reports no count of its own, so it holds where the
      // download left off until the step is done.
      DownloadProgress(unpacking: true) => fetched,
      _ => fetched * (progress.fraction ?? 0),
    };
    return (done + within) / count;
  }
}

/// A step installed through one of the app's download catalogs.
abstract class DownloadSetupStep extends SetupStep {
  const DownloadSetupStep();

  /// The catalog it downloads through, and its id there.
  ProviderListenable<DownloadState> get downloads;
  String get downloadId;

  @override
  ProviderListenable<Object?> get changes => downloads;

  @override
  DownloadProgress? progressOf(Ref ref) =>
      ref.read(downloads).active[downloadId];

  @override
  Phrase? failureOf(Ref ref) =>
      switch (ref.read(downloads).failures[downloadId]) {
        final failure? => Verbatim(failure),
        null => null,
      };
}

/// models.dev's catalog, which names every model a picker lists and says
/// what each costs and can do. Fetched on the first launch, and on any
/// later one whose copy has gone; a skip leaves the pickers listing bare
/// ids until the next launch fetches it.
class ModelCatalogSetup extends SetupStep {
  const ModelCatalogSetup();

  @override
  Phrase get name => Phrase((tr) => tr.devices.theModelCatalog);

  @override
  Phrase get subtitle => Phrase((tr) => tr.devices.downloadingModelCatalog);

  @override
  Phrase? get whenSkipped => Phrase((tr) => tr.devices.itIsFetchedAgainOn);

  @override
  bool get repeats => true;

  @override
  ProviderListenable<bool> get done => modelCatalogFetchedProvider;

  @override
  ProviderListenable<Object?> get changes => _catalogFetchProvider;

  @override
  bool get counts => false;

  @override
  DownloadProgress? progressOf(Ref ref) => null;

  @override
  Phrase? failureOf(Ref ref) => ref.read(_catalogFetchProvider)
      ? Phrase((tr) => tr.devices.modelsDevDidNotSend)
      : null;

  @override
  void start(Ref ref) =>
      unawaited(ref.read(_catalogFetchProvider.notifier).fetch());

  @override
  String status(DownloadProgress? progress, Translations tr) =>
      tr.devices.downloadingName(name: name.said(tr));
}

final _catalogFetchProvider = NotifierProvider.autoDispose<_CatalogFetch, bool>(
  _CatalogFetch.new,
);

/// The setup's fetch of models.dev, holding whether it failed.
class _CatalogFetch extends Notifier<bool> {
  @override
  bool build() => false;

  Future<void> fetch() async {
    state = false;
    final fetched = await ref.read(modelCatalogRefresherProvider).refresh();
    if (!fetched && ref.mounted) state = true;
  }
}

class AlpineSetup extends DownloadSetupStep {
  const AlpineSetup(this._linux, {required this.repeats});

  final LinuxHost _linux;

  /// On a later launch, to replace a pick that is none this device runs.
  @override
  final bool repeats;

  /// The rootfs first startup installs: the one this device is offered.
  Rootfs get _default => _linux.catalog.first;

  @override
  Phrase get name => Verbatim(_default.name);

  @override
  Phrase get subtitle =>
      Phrase((tr) => tr.devices.settingUpTheTerminalEnvironment);

  @override
  Phrase? get whenSkipped => Phrase((tr) => tr.devices.installLaterInTerminal);

  @override
  ProviderListenable<DownloadState> get downloads => rootfsDownloadsProvider;

  @override
  String get downloadId => _default.id;

  @override
  ProviderListenable<bool> get done =>
      appSettingsProvider.select((s) => _linux.offered(s.rootfsId) != null);

  @override
  void start(Ref ref) {
    if (ref.read(installedRootfsProvider).contains(_default.id)) {
      ref.read(appSettingsProvider.notifier).setRootfs(_default.id);
    } else {
      ref.read(rootfsDownloadsProvider.notifier).install(_default);
    }
  }

  @override
  void listen(Ref ref) =>
      ref.listen<Set<String>>(installedRootfsProvider, (_, installed) {
        if (installed.contains(_default.id)) {
          ref.read(appSettingsProvider.notifier).setRootfs(_default.id);
        }
      });
}

/// The catalog's own rescan picks a first download, so there is nothing to
/// listen for.
class HeliumSetup extends DownloadSetupStep {
  const HeliumSetup();

  @override
  Phrase get name => const Verbatim("Helium");

  @override
  Phrase get subtitle => Phrase((tr) => tr.devices.settingUpTheEmbeddedBrowser);

  @override
  Phrase? get whenSkipped =>
      Phrase((tr) => tr.devices.installLaterInAgentBrowser);

  @override
  ProviderListenable<DownloadState> get downloads =>
      embeddedBrowserDownloadsProvider;

  @override
  String get downloadId => EmbeddedBrowserDownloads.id;

  @override
  ProviderListenable<bool> get done =>
      appSettingsProvider.select((s) => s.agentBrowser != null);

  @override
  void start(Ref ref) {
    if (ref.read(agentBrowserProvider).embedded.installedVersion != null) {
      ref.read(appSettingsProvider.notifier).setAgentBrowser(embeddedBrowserId);
    } else {
      ref
          .read(embeddedBrowserDownloadsProvider.notifier)
          .install(EmbeddedBrowserDownloads.id);
    }
  }
}

/// Where the first launch's setup has got: the step it is on and where that
/// step's download is, or no step once every one is done or skipped.
typedef SetupState = ({
  SetupStep? step,
  int index,
  DownloadProgress? progress,
  Phrase? failure,
});

/// The first launch's setup, run over this device's plan: each step started
/// when the one before it is done or skipped. A skip lasts as long as the
/// setup page does; the tour being finished is what stops it coming back.
final firstRunSetupProvider =
    NotifierProvider.autoDispose<FirstRunSetup, SetupState>(FirstRunSetup.new);

class FirstRunSetup extends Notifier<SetupState> {
  final _skipped = <SetupStep>{};
  SetupStep? _started;

  // Read, not watched: a rebuild would make a new notifier and lose the skips.
  late final SetupPlan plan = ref.read(setupPlanProvider);

  @override
  SetupState build() {
    for (final step in plan.steps) {
      step.listen(ref);
      ref.listen(step.done, (_, _) => state = _current());
      ref.listen(step.changes, (_, _) => state = _current());
    }
    return _current();
  }

  SetupState _current() {
    final steps = plan.steps;
    final index = steps.indexWhere(
      (s) => !_skipped.contains(s) && !ref.read(s.done),
    );
    if (index < 0) {
      return (step: null, index: steps.length, progress: null, failure: null);
    }
    final step = steps[index];
    if (step != _started) {
      _started = step;
      // Out of the build: starting is a provider write.
      Future.microtask(() {
        if (ref.mounted) step.start(ref);
      });
    }
    return (
      step: step,
      index: index,
      progress: step.progressOf(ref),
      failure: step.failureOf(ref),
    );
  }

  void retry() => state.step?.start(ref);

  void skip() {
    if (state.step case final step? when step.skippable) {
      _skipped.add(step);
      state = _current();
    }
  }
}

/// The tour's Done: the licence's tick stored, and a "Welcome to Entoli"
/// chat opened in the default project, whose library holds the skill. The
/// `/entoli-welcome-party` skill is its first message, so its instructions
/// reach every turn the way any skill message's do, its greeting under it.
Future<void> finishWelcomeTour(ProviderContainer app) async {
  try {
    final tr = app.read(translationProvider);
    final id = await seedAnsweredChat(
      app,
      title: tr.devices.welcomeToEntoli,
      prompt: "/entoli-welcome-party",
      reply: _greeting.said(tr),
    );
    app.read(selectedProjectProvider.notifier).select(localProject(null));
    app.read(selectedChatIdProvider.notifier).select(id);
  } catch (e) {
    logFailure("welcome", "could not start the welcome chat", e);
  }
  await app.read(appSettingsProvider.notifier).finishTour();
}

/// Opens the newest welcome chat of the default project, where there is one:
/// the welcome tour made it, and replaying the tour makes another.
Future<void> openWelcomeChat(ProviderContainer app) async {
  final repo = app.read(chatRepositoryProvider);
  final title = app.read(translationProvider).devices.welcomeToEntoli;
  ChatState? found;
  for (final chat in await repo.listChats()) {
    if (chat.project != null || chat.title != title) continue;
    if (found == null || chat.updatedAt.isAfter(found.updatedAt)) found = chat;
  }
  if (found == null) return;
  app.read(selectedProjectProvider.notifier).select(localProject(null));
  app.read(selectedChatIdProvider.notifier).select(found.id);
}

/// A new chat holding [reply] to [prompt] as a finished turn, with no turn run
/// for either. Returns its id.
Future<String> seedAnsweredChat(
  ProviderContainer app, {
  String? title,
  String? project,
  required String prompt,
  required String reply,
}) async {
  final repo = app.read(chatRepositoryProvider);
  final chat = await repo.createChat(title: title, project: project);
  final answer = Message(
    id: const Uuid().v4(),
    role: MessageRole.assistant,
    createdAt: DateTime.now(),
    parts: [MessagePart.text(text: reply)],
  );
  await repo.append(chat.state.id, [
    ...recordsOf([repo.composeUserPrompt(prompt, project: project), answer]),
    ChatRecord.turnEnd(messageId: answer.id, reason: TurnEnd.done),
  ]);
  return chat.state.id;
}

final _greeting = Phrase((tr) => tr.devices.helloWelcomeToEntoliIm);
