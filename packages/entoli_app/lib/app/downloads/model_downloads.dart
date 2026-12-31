import "dart:async";

import "package:entoli_core/model/download.dart";
import "package:entoli_core/model/l10n/translation.dart";
import "../../core/l10n/translation.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/installable.dart";
import "package:entoli_core/model/local_model.dart";
import "package:entoli_core/model/voice_model.dart";
import "package:entoli_core/model/voice_model_store.dart";

import "../../providers.dart";
import "../voice/voice_slots.dart" show voiceRecognitionSlot;
import "downloads.dart";

/// Every on-device model's half of [Downloads], text and voice alike: each
/// [Installable] says where it comes from and goes. The largest downloads the
/// app makes, a couple of gigabytes for a text model, which is what makes the
/// notification matter more here than anywhere else it is used.
class ModelDownloads extends Downloads<Installable> {
  /// The model whose own directory holds tinylid, one file every pack shares.
  static final _lidModel = tinyAsrLid;

  /// tinylid's install while one is running: a second pack started meanwhile
  /// waits for it instead of writing the same directory twice.
  Future<void>? _lid;

  @override
  String idOf(Installable model) => model.id;

  /// Every entry can be fetched wherever its catalogue is drawn, and each is
  /// drawn only where something can run it. A TinyASR pack brings the shared
  /// tinylid with it the first time one is installed.
  @override
  Download? begin(Installable model) {
    if (model case InstallableVoiceModel(model: TinyAsrPack())) {
      final ahead =
          ref.read(voiceModelStoreProvider).downloadedOfSync(_lidModel.id) ==
              null
          ? _lidModel.bytes
          : 0;
      final total = model.bytes + ahead;
      return Download(
        bytes: total,
        progress: ahead == 0
            ? model.install()
            : _packAfterLid(model, ahead, total),
      );
    }
    return Download(bytes: model.bytes, progress: model.install());
  }

  /// A pack's download with the shared tinylid ahead of it, for the first pack
  /// installed. One bar covers both; cancelling stops the pack, and a tinylid
  /// already under way finishes as another pack may be waiting on it.
  Stream<DownloadProgress> _packAfterLid(
    Installable pack,
    int ahead,
    int total,
  ) {
    final store = ref.read(voiceModelStoreProvider);
    late StreamController<DownloadProgress> out;
    StreamSubscription<DownloadProgress>? part;
    var cancelled = false;
    DownloadProgress at(DownloadProgress p, int offset) => DownloadProgress(
      received: offset + p.received,
      total: total,
      unpacking: p.unpacking,
    );
    void fail(Object e, StackTrace s) {
      if (cancelled || out.isClosed) return;
      out.addError(e, s);
      unawaited(out.close());
    }

    Future<void> run() async {
      try {
        await _installLid(store, (p) {
          if (!cancelled && !out.isClosed) out.add(at(p, 0));
        });
        if (cancelled || out.isClosed) return;
        part = pack.install().listen(
          (p) => out.add(at(p, ahead)),
          onError: fail,
          onDone: () => unawaited(out.close()),
          cancelOnError: true,
        );
      } catch (e, s) {
        fail(e, s);
      }
    }

    out = StreamController<DownloadProgress>(
      onListen: () => unawaited(run()),
      onPause: () => part?.pause(),
      onResume: () => part?.resume(),
      onCancel: () {
        cancelled = true;
        return part?.cancel();
      },
    );
    return out.stream;
  }

  /// Installs tinylid once, however many packs are asked for at the same
  /// time: a pack that finds another's run under way waits for it, and tries
  /// itself if that run left nothing behind. [report] hears the run this call
  /// started.
  Future<void> _installLid(
    VoiceModelStore store,
    void Function(DownloadProgress) report,
  ) async {
    while (await store.directoryOf(_lidModel) == null) {
      if (_lid case final running?) {
        await running;
        continue;
      }
      final done = Completer<void>();
      _lid = done.future;
      try {
        await for (final p in store.install(_lidModel)) {
          report(p);
        }
      } finally {
        _lid = null;
        if (!done.isCompleted) done.complete();
      }
      return;
    }
  }

  @override
  String nameOf(Installable model) => model.name;

  @override
  String get plural => "models";

  @override
  String several(Translations tr, int n) => tr.models.nModels(n: n);

  /// One added by link leaves [addedLocalModelsProvider] once it is on disk,
  /// where it is listed as downloaded like any other.
  @override
  Future<void> rescan() async {
    await ref.read(installedVoiceModelsProvider.notifier).refresh();
    await ref.read(installedLocalModelsProvider.notifier).refresh();
    ref
        .read(addedLocalModelsProvider.notifier)
        .drop(ref.read(installedLocalModelsProvider));
  }

  /// One added by link and stopped before it arrived goes with its row.
  @override
  void cancel(String id) {
    super.cancel(id);
    ref.read(addedLocalModelsProvider.notifier).drop({id});
  }

  /// Stop using it before it goes, which is the load-bearing half of a
  /// delete: a pick left naming it would come back with a later download of
  /// the same model, and the server has a text model's file open, so deleting
  /// under it leaves a model answering out of a file that is no longer there.
  ///
  /// The whole pool is stopped rather than the one model: a delete is rare,
  /// whatever else was up reloads on the next turn that asks for it, and a
  /// pool that can drop one member by name is a second way to get the list
  /// wrong.
  @override
  Future<void> unpick(Installable model) async {
    final settings = ref.read(appSettingsProvider.notifier);
    await settings.forgetModel((
      providerId: localProviderId,
      modelId: model.id,
    ));
    // TinyASR's pick is the model, not a pack: it goes with the last pack.
    if (model case InstallableVoiceModel(model: final TinyAsrPack pack)) {
      final remaining = _runnablePacks(except: pack.id);
      if (remaining.isEmpty) {
        await settings.forgetModel((
          providerId: localProviderId,
          modelId: tinyAsrModelId,
        ));
      } else {
        // A language no remaining pack covers would stay picked and be heard
        // as another: clear it where TinyASR is what listens.
        final pick = voiceRecognitionSlot.pick(
          ref.read(resolvedSettingsProvider),
        );
        final listening =
            pick?.providerId == localProviderId &&
            pick?.modelId == tinyAsrModelId;
        final language = ref.read(appSettingsProvider).voiceLanguage;
        if (listening &&
            language != null &&
            tinyAsrPackFor(language, remaining) == null) {
          await settings.setVoiceLanguage(null);
        }
      }
    }
    final engine = ref.read(localEngineProvider);
    if (engine.running.value.any((each) => each.modelId == model.id)) {
      await engine.stopAll();
    }
  }

  /// The installed packs this build can run, one optionally left out.
  Iterable<TinyAsrPack> _runnablePacks({String? except}) {
    final runs = ref.read(voiceModelRunsProvider);
    return ref
        .read(voiceModelStoreProvider)
        .downloadedSync()
        .whereType<TinyAsrPack>()
        .where((pack) => pack.id != except && runs(pack));
  }

  /// The shared tinylid goes with the last pack: nothing would use it. A pack
  /// still downloading needs it, and one this build cannot run is kept beside
  /// it for one that can.
  @override
  Future<void> erase(Installable model) async {
    await model.delete();
    if (model is! InstallableVoiceModel || model.model is! TinyAsrPack) return;
    final store = ref.read(voiceModelStoreProvider);
    final installing = state.active.keys.any(
      (id) => id != model.id && tinyAsrPackById(id) != null,
    );
    final left = store.downloadedSync().whereType<TinyAsrPack>();
    if (!installing &&
        left.isEmpty &&
        store.downloadedOfSync(_lidModel.id) != null) {
      await store.delete(_lidModel);
    }
  }
}

final modelDownloadsProvider = NotifierProvider<ModelDownloads, DownloadState>(
  ModelDownloads.new,
);

/// Models added by link this session that are not on disk yet: a row each,
/// with its bar, until the download lands or is cancelled. A failed one stays
/// with the button to try again.
class AddedLocalModels extends Notifier<List<LocalModel>> {
  @override
  List<LocalModel> build() => const [];

  void add(LocalModel model) => state = [...state, model];

  void drop(Set<String> ids) {
    if (state.any((model) => ids.contains(model.id))) {
      state = [
        for (final model in state)
          if (!ids.contains(model.id)) model,
      ];
    }
  }
}

final addedLocalModelsProvider =
    NotifierProvider<AddedLocalModels, List<LocalModel>>(AddedLocalModels.new);
