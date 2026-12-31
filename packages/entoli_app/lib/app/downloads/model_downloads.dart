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
  @override
  String idOf(Installable model) => model.id;

  /// Every entry can be fetched wherever its catalogue is drawn, and each is
  /// drawn only where something can run it.
  @override
  Download? begin(Installable model) =>
      Download(bytes: model.bytes, progress: model.install());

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
      final runs = ref.read(voiceModelRunsProvider);
      final remaining = [
        for (final each
            in ref
                .read(voiceModelStoreProvider)
                .downloadedSync()
                .whereType<TinyAsrPack>())
          if (each.id != pack.id && runs(each)) each,
      ];
      if (remaining.isEmpty) {
        await settings.forgetModel((
          providerId: localProviderId,
          modelId: tinyAsrModelId,
        ));
      } else {
        // A language the deleted pack alone covered would stay picked and be
        // heard as another: clear it where TinyASR is what listens.
        final pick = voiceRecognitionSlot.pick(
          ref.read(resolvedSettingsProvider),
        );
        final listening =
            pick?.providerId == localProviderId &&
            pick?.modelId == tinyAsrModelId;
        final language = ref.read(appSettingsProvider).voiceLanguage;
        if (listening &&
            language != null &&
            pack.codes.contains(language) &&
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

  @override
  Future<void> erase(Installable model) => model.delete();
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
