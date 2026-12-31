import "package:collection/collection.dart";

import "download.dart";
import "installable.dart";
import "l10n/translation.dart";
import "voice_model.dart";

class InstallableVoiceModel implements Installable {
  const InstallableVoiceModel(this.model, this.store, {this._note});

  final VoiceModel model;
  final VoiceModelStore store;

  /// Over the model's own, which a record does not keep.
  final Phrase? _note;

  @override
  String get id => model.id;

  @override
  String get name => model.name;

  @override
  int get bytes => model.bytes;

  @override
  ModelFacts get facts => (
    parameters: model.parameters,
    languages: model.languages,
    bytes: model.bytes,
    quantisation: null,
    context: null,
    voices: switch (model) {
      SpeechModel(:final speakers) => speakers,
      _ => null,
    },
    licence: model.licence,
  );

  @override
  Phrase? get note => _note ?? model.note;

  @override
  bool get multilingual => model.multilingual;

  @override
  Stream<DownloadProgress> install() => store.install(model);

  @override
  Future<void> delete() => store.delete(model);
}

/// Where the voice models are kept, and what fetching one costs.
///
/// **Not under the data directory.** Models are re-downloadable, and
/// `backup.dart` zips the data directory whole, so one in there would put
/// hundreds of megabytes into every export, and a restore that replaces it
/// would drag them across machines and wipe what was already downloaded.
abstract class VoiceModelStore {
  const VoiceModelStore();

  /// The ids that are installed and whole. A directory a download was killed
  /// halfway through is not one: [install] writes its marker last.
  Future<Set<String>> installed();

  /// What is installed, as each download's record describes it; read
  /// synchronously, by pickers, so answered from what [installed] last found.
  List<VoiceModel> downloadedSync();

  VoiceModel? downloadedOfSync(String id) =>
      downloadedSync().firstWhereOrNull((m) => m.id == id);

  /// What a setting's [id] names: a download's record, which outlives the
  /// catalog dropping it, else the catalog's entry.
  VoiceModel? modelOf(String? id) =>
      id == null ? null : downloadedOfSync(id) ?? voiceModelById(id);

  Future<String?> directoryOf(VoiceModel model);

  /// Fetch [model] and unpack it, reporting as it goes. The stream closes when
  /// the model is installed and errors if it cannot be; **cancelling the
  /// subscription cancels the download** and leaves nothing behind.
  Stream<DownloadProgress> install(VoiceModel model);

  Future<void> delete(VoiceModel model);
}
